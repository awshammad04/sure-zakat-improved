require "test_helper"
require Rails.root.join("test/support/zakat_test_helper").to_s

# What a report stores: validation of the user's own inputs, which accounts
# are eligible, and the safe conversion of reports saved before this version.
class ZakatAssessmentTest < ActiveSupport::TestCase
  include ZakatTestHelper

  setup do
    setup_zakat_clock
    @cash = zakat_account("Cash JOD", opening: 9_000)
  end

  test "a share must be between 0 and 100 with at most four decimals, checked on the server" do
    assessment = ZakatAssessment.create!(user: zakat_user, as_of_date: AS_OF)
    choice = assessment.account_choices.build(account: @cash)

    choice.share_percent = "40.12345"
    refute choice.valid?
    assert choice.errors.added?(:share_percent, :too_precise)

    choice.share_percent = "100.5"
    refute choice.valid?

    choice.share_percent = "-1"
    refute choice.valid?

    choice.share_percent = ""
    assert choice.valid?
    refute choice.valid?(:cash_details), "the drawer needs a share"

    choice.share_percent = "37.5"
    choice.interest_status = "none"
    assert choice.valid?(:cash_details)
    assert_equal BigDecimal("0.375"), choice.share_fraction
    assert_equal "partly_mine", choice.ownership
  end

  test "the drawer needs the interest question answered, and a property needs a purpose" do
    assessment = ZakatAssessment.create!(user: zakat_user, as_of_date: AS_OF)
    choice = assessment.account_choices.build(account: @cash, share_percent: 100)
    refute choice.valid?(:cash_details)
    assert choice.errors.added?(:interest_status, :inclusion, value: nil)

    land = zakat_asset("Land", value: 1_000)
    asset_choice = assessment.account_choices.build(account: land, included: false)
    refute asset_choice.valid?(:asset_details)
    asset_choice.purpose = "personal"
    assert asset_choice.valid?(:asset_details)
    asset_choice.purpose = "trade"
    refute asset_choice.valid?(:asset_details), "stock held for sale needs a share"
  end

  test "persisting and reading an answer gives back the same answer for the same account and report" do
    assessment = ZakatAssessment.create!(user: zakat_user, as_of_date: AS_OF)
    assessment.account_choices.create!(account: @cash, share_percent: "12.3456", interest_status: "present", interest_amount: "10.5")
    choice = ZakatAssessment.find(assessment.id).account_choices.find_by!(account: @cash)

    assert_equal "partly_mine", choice.ownership
    assert_equal BigDecimal("12.3456"), choice.share_percent
    assert_equal BigDecimal("10.5"), choice.interest_amount
  end

  test "answers that no longer apply are cleared, so a later change cannot revive them" do
    assessment = ZakatAssessment.create!(user: zakat_user, as_of_date: AS_OF)
    choice = assessment.account_choices.create!(account: @cash, share_percent: 40, interest_status: "present", interest_amount: 50)
    choice.update!(share_percent: 100, interest_status: "none")

    assert_equal "all_mine", choice.reload.ownership
    assert_nil choice.interest_amount
  end

  test "every manual cash account of the user counts, whatever its subtype" do
    wallet = zakat_account("Wallet", opening: 100, subtype: "cash")
    envelope = zakat_account("Envelope", opening: 50, subtype: nil)

    eligible = ZakatAssessment.eligible_accounts_for(zakat_user)
    assert_includes eligible, wallet
    assert_includes eligible, envelope
    refute_includes ZakatAssessment.unsupported_owned_accounts_for(zakat_user), wallet
  end

  test "a report date in the future is rejected" do
    assessment = ZakatAssessment.new(user: zakat_user, as_of_date: TODAY + 1)

    refute assessment.valid?
    assert assessment.errors.added?(:as_of_date, :in_future)
  end

  test "an entered rate needs a positive rate, a past date and a source" do
    assessment = ZakatAssessment.create!(user: zakat_user, as_of_date: AS_OF)
    assessment.set_rate_override("EGP", rate: 0, on: AS_OF, source_title: "")

    refute assessment.valid?
    assert assessment.errors.added?(:rate_overrides, :invalid)
  end

  test "only the user's own manual checking and savings accounts are eligible, in any currency" do
    usd = zakat_account("Savings USD", opening: 10, currency: "USD", subtype: "savings")
    member = zakat_account("Member cash", opening: 10, owner: users(:family_member))
    other_family = accounts(:depository)
    eligible = ZakatAssessment.eligible_accounts_for(zakat_user).pluck(:id)

    assert_includes eligible, @cash.id
    assert_includes eligible, usd.id
    refute_includes eligible, member.id
    refute_includes eligible, other_family.id
  end

  test "a report saved before this version keeps its meaning when converted" do
    savings = zakat_account("Savings JOD", opening: 0, subtype: "savings")
    left_out = zakat_account("Left out", opening: 5)
    assessment = ZakatAssessment.create!(user: zakat_user, as_of_date: AS_OF)
    assessment.update_columns(
      inputs_version: 1, methodology_version: "PS-CASH-V1", currency: "JOD",
      account_ids: [ @cash.id, savings.id ], ownership_status: "confirmed", coverage_status: "complete",
      restricted_funds_status: "none", interest_status: "unknown",
      nisab_kind: "published", nisab_amount: 7_000, nisab_source_title: "Synthetic legacy source", nisab_source_date: AS_OF - 2,
      debt_status: "confirmed", debt_amount: 120,
      hawl_start_date: HAWL_START, hawl_due_date: AS_OF, hawl_start_status: "confirmed", hawl_depletion_status: "not_depleted",
      attested_scope: { "as_of" => AS_OF.iso8601, "account_ids" => [ @cash.id, savings.id ].map(&:to_s).sort, "currency" => "JOD" },
      attested_hawl_start_balance: 9_000
    )

    assessment.reload.upgrade_legacy_inputs!
    assessment.reload

    assert_equal 2, assessment.inputs_version
    assert_equal "PS-CASH-V2", assessment.methodology_version
    assert_equal [ @cash.id, savings.id ].sort, assessment.included_account_ids.sort
    refute assessment.account_choices.find_by(account: left_out).included?
    assert_equal %w[all_mine], assessment.account_choices.select(&:included?).map(&:ownership).uniq
    assert_equal %w[unknown], assessment.account_choices.select(&:included?).map(&:interest_status).uniq
    assert assessment.coverage_confirmed?

    debt = assessment.debt_items.sole
    assert_equal [ "manual", BigDecimal("120"), "JOD", AS_OF ], [ debt.kind, debt.amount, debt.currency, debt.due_on ]
    assert_equal "legacy", assessment.hawl_start_source
    assert_equal AS_OF, assessment.hawl_due_date
    # The threshold typed then is not carried over; the legacy columns stay
    # as they were.
    refute ZakatAssessment.column_names.any? { |name| name.start_with?("nisab_override") }
    assert_equal BigDecimal("7000"), assessment[:nisab_amount]
  end

  test "answers given for another date or accounts are not carried over" do
    assessment = ZakatAssessment.create!(user: zakat_user, as_of_date: AS_OF)
    assessment.update_columns(
      inputs_version: 1, currency: "JOD", account_ids: [ @cash.id ], ownership_status: "confirmed", coverage_status: "complete",
      attested_scope: { "as_of" => (AS_OF - 30).iso8601, "account_ids" => [ @cash.id.to_s ], "currency" => "JOD" }
    )
    assessment.reload.upgrade_legacy_inputs!
    choice = assessment.reload.account_choices.find_by!(account: @cash)

    assert choice.included?
    assert_nil choice.ownership
    refute assessment.coverage_confirmed?
  end

  test "a legacy debt in another currency stays in that currency" do
    assessment = ZakatAssessment.create!(user: zakat_user, as_of_date: AS_OF)
    assessment.update_columns(inputs_version: 1, currency: "USD", account_ids: [], debt_status: "confirmed", debt_amount: 300, nisab_amount: 7_000)
    assessment.reload.upgrade_legacy_inputs!

    assert_equal "USD", assessment.reload.debt_items.sole.currency
  end

  test "a Hawl the earlier version had not confirmed is not carried over; the records decide it" do
    with_test_publication(7_000)
    assessment = ZakatAssessment.create!(user: zakat_user, as_of_date: AS_OF)
    assessment.update_columns(
      inputs_version: 1, currency: "JOD", account_ids: [ @cash.id ],
      hawl_start_date: HAWL_START, hawl_due_date: AS_OF + 30, hawl_start_status: "unknown", hawl_depletion_status: "not_depleted",
      attested_scope: { "as_of" => AS_OF.iso8601, "account_ids" => [ @cash.id.to_s ], "currency" => "JOD" }
    )
    assessment.reload.upgrade_legacy_inputs!
    assessment.reload

    assert_nil assessment.hawl_due_date
    assert_nil assessment.hawl_depletion_status
    choice = assessment.account_choices.find_by!(account: @cash)
    choice.update!(share_percent: 100)
    assert_nil assessment.reload.evaluation(today: TODAY).hawl_info

    choice.update!(interest_status: "none")
    info = assessment.reload.evaluation(today: TODAY).hawl_info
    assert_equal HAWL_START, info.start
    assert_equal AS_OF, info.due
  end

  test "dates outside the years both calendars can show are refused" do
    assessment = ZakatAssessment.new(user: zakat_user, as_of_date: Date.new(202, 12, 4))
    refute assessment.valid?
    assert assessment.errors.added?(:as_of_date, :out_of_range)

    assessment = ZakatAssessment.create!(user: zakat_user, as_of_date: AS_OF)
    assessment.hawl_due_date = Date.new(2207, 1, 1)
    refute assessment.valid?
    assert assessment.errors.added?(:hawl_due_date, :out_of_range)
  end
end

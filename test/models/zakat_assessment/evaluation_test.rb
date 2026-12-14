require "test_helper"
require Rails.root.join("test/support/zakat_test_helper").to_s

# A whole report read from Sure's real balances: shares, adjustments, dated
# conversion to JOD, the Nisab and the result. Balances come only from the
# real sync; rates come from the cache the job fills.
class ZakatAssessment::EvaluationTest < ActiveSupport::TestCase
  include ZakatTestHelper

  setup do
    setup_zakat_clock
    @jod = zakat_account("Cash JOD", opening: 6_000)
    @usd = zakat_account("Savings USD", opening: 4_000, currency: "USD", subtype: "savings")
    seed_quote("USD", on: AS_OF, rate: "0.709")
    seed_series("USD", rate: "0.709")
  end

  def fixture_report(usd_answers = { share_percent: 40 }, **options)
    assessment = zakat_report({ @jod => "all_mine", @usd => usd_answers }, debts: false, **options)
    assessment.debt_items.create!(kind: "manual", name: "Rent owed", amount: 100, currency: "JOD", due_on: AS_OF - 3)
    confirm_debts(assessment)
    assessment.reload
  end

  test "the arithmetic fixture end to end: 6,000 JOD + 40% × 4,000 USD × 0.709 − 100 JOD = 7,034.400, Zakat 175.860 JOD" do
    with_test_publication(7_000)
    evaluation = evaluate(fixture_report)
    result = evaluation.result

    assert_equal BigDecimal("7134.4"), result.cash_total
    assert_equal BigDecimal("100"), result.debt_total
    assert_equal BigDecimal("7034.4"), result.base
    assert_equal :above, result.comparison
    assert_equal :zakat_due, result.verdict
    assert_equal BigDecimal("175.86"), result.amount
    assert_equal BigDecimal("1600"), evaluation.account_lines.find { |line| line.account == @usd }.owned
  end

  test "cash evidence query count stays constant when ten accounts are selected" do
    accounts = [ @jod, @usd ] + 8.times.map do |index|
      zakat_account("Batch savings #{index + 1}", opening: 1_000 + index, opened_on: AS_OF - index - 1)
    end
    snapshots = [ 1, 10 ].map do |count|
      assessment = zakat_report(accounts.first(count).index_with { "all_mine" }, debts: false)
      readings = nil
      queries = capture_sql_queries do
        assessment.read_snapshot do |snapshot|
          readings = ZakatAssessment::CashReader.new(snapshot).snapshot.readings
        end
      end

      assert_equal accounts.first(count).index_with(&:balance), readings.to_h { |line| [ line.account, line.balance ] }
      queries.grep(/FROM "(?:entries|balances|valuations)"/)
    end

    assert_equal snapshots.first.size, snapshots.last.size
  end

  test "the same fixture against a gold-based estimate is an estimated Zakat, never a due one" do
    seed_gold_for_nisab(7_000)
    result = evaluate(fixture_report).result

    assert_equal :estimated, result.verdict
    assert_equal BigDecimal("175.86"), result.amount
    assert_includes result.conditions, :nisab_estimated
  end

  test "a base equal to Nisab is At Nisab" do
    with_test_publication(7_000)

    jod = zakat_account("Exact JOD", opening: BigDecimal("5965.6"))
    assessment = zakat_report({ jod => "all_mine", @usd => { share_percent: 40 }, @jod => { included: false } }, debts: false)
    assessment.debt_items.create!(kind: "manual", name: "Rent owed", amount: 100, currency: "JOD", due_on: AS_OF)
    confirm_debts(assessment)
    result = evaluate(assessment).result

    assert_equal BigDecimal("7000"), result.base
    assert_equal :at, result.comparison
    assert_equal BigDecimal("175"), result.amount
  end

  test "an unanswered share stops the result and never becomes 0% or 100%" do
    with_test_publication(7_000)
    evaluation = evaluate(fixture_report({ share_percent: nil }))

    assert_equal :review_needed, evaluation.result.verdict
    assert_includes evaluation.reasons.map(&:key), :ownership_unanswered
    line = evaluation.account_lines.find { |l| l.account == @usd }
    assert_nil line.share
    assert_nil line.converted_eligible
    assert_equal BigDecimal("6000"), evaluation.known_cash_total
  end

  test "0% leaves the account out without asking about interest; 100% counts in full; an old Not sure counts as unanswered" do
    with_test_publication(1_000)
    zero = evaluate(fixture_report({ share_percent: 0, interest_status: nil }))
    full = evaluate(fixture_report({ share_percent: 100 }))

    assert_equal BigDecimal("6000"), zero.result.cash_total
    assert_equal BigDecimal("8836"), full.result.cash_total

    legacy = fixture_report({ share_percent: 100 })
    legacy.account_choices.find_by!(account: @usd).update_columns(ownership: "not_sure", share_percent: nil)
    assert_includes evaluate(legacy).reasons.map(&:key), :ownership_unanswered
  end

  test "the first report includes every eligible account and declares nothing" do
    seed_gold_for_nisab(7_000)
    ZakatAssessment.where(user: zakat_user).delete_all
    assessment = ZakatAssessment.start_for!(zakat_user)
    assessment.update!(as_of_date: AS_OF)
    evaluation = evaluate(assessment)

    assert_equal [ @jod.id, @usd.id ].sort, assessment.included_account_ids.sort
    assert assessment.account_choices.all? { |choice| choice.share_fraction.nil? && choice.interest_status.nil? }
    assert_equal :review_needed, evaluation.result.verdict
    assert_equal 2, evaluation.reasons.count { |reason| reason.key == :ownership_unanswered }
  end

  test "a new eligible account is shown as new, never added silently" do
    with_test_publication(7_000)
    assessment = fixture_report
    later = zakat_account("Opened later", opening: 50)

    evaluation = evaluate(assessment)
    assert_equal [ later ], evaluation.undecided_accounts
    refute_includes assessment.reload.included_account_ids, later.id
    assert_includes evaluation.reasons.map(&:key), :new_accounts
    assert_equal :review_needed, evaluation.result.verdict
  end

  test "unseparated interest in the user's share is left out, in the account currency" do
    with_test_publication(1_000)
    assessment = fixture_report({ share_percent: 40, interest_status: "present", interest_amount: 100 })
    line = evaluate(assessment).account_lines.find { |l| l.account == @usd }

    assert_equal BigDecimal("1500"), line.eligible # 1,600 owned − 100
    assert_equal BigDecimal("1063.5"), line.converted_eligible
  end

  test "interest that exceeds the user's share needs review instead of going negative" do
    with_test_publication(1_000)
    evaluation = evaluate(fixture_report({ share_percent: 40, interest_status: "present", interest_amount: 1_700 }))

    assert_includes evaluation.reasons.map(&:key), :interest_exceeds_share
    assert_equal :review_needed, evaluation.result.verdict
  end

  test "an unanswered interest question stops the result" do
    with_test_publication(1_000)
    evaluation = evaluate(fixture_report({ share_percent: 100, interest_status: nil }))

    assert_includes evaluation.reasons.map(&:key), :details_unanswered
  end

  test "a share recorded from a later date does not apply to an earlier report date" do
    with_test_publication(1_000)
    evaluation = evaluate(fixture_report({ share_percent: 40, ownership_effective_on: AS_OF + 1 }))

    assert_includes evaluation.reasons.map(&:key), :ownership_not_for_date
  end

  test "a missing rate waits; a stale or unsupported one stops the result with a fix, and none is ever 1" do
    with_test_publication(1_000)
    ZakatRateQuote.where(base: "USD").delete_all
    assert_equal :updating, evaluate(fixture_report).result.verdict

    seed_quote("USD", on: AS_OF, rate: "0.709", quoted_on: AS_OF - 9)
    evaluation = evaluate(fixture_report)
    assert_equal :review_needed, evaluation.result.verdict
    assert_includes evaluation.reasons.map(&:key), :rate_stale
  end

  test "a rate from an earlier day makes the result an estimate" do
    with_test_publication(7_000)
    ZakatRateQuote.where(base: "USD").delete_all
    seed_quote("USD", on: AS_OF, rate: "0.709", quoted_on: AS_OF - 2)
    result = evaluate(fixture_report).result

    assert_equal :estimated, result.verdict
    assert_includes result.conditions, :rate_estimated
  end

  test "a threshold saved by the earlier version is never used; the Nisab comes from gold" do
    seed_gold_for_nisab(7_000)
    assessment = fixture_report
    assessment.update_columns(currency: "JOD", nisab_amount: 9_000, inputs_version: 1)
    assessment.reload.upgrade_legacy_inputs!
    nisab = evaluate(assessment).nisab

    assert_equal :gold_estimate, nisab.kind
    assert_equal BigDecimal("7000"), nisab.amount.round(6)
  end

  test "in Ramadan 1447 the Nisab follows the gold price like every other day; the announcement is shown for reference" do
    announcement = ZakatAssessment::Nisab::PUBLICATIONS.first
    ramadan = Date.new(2026, 3, 1)
    seed_quote("XAU", on: ramadan, rate: gold_per_ounce_for(9_000))
    seed_gold_for_nisab(7_000, series: false)
    assessment = ZakatAssessment.create!(user: zakat_user, as_of_date: ramadan)
    rates = ZakatAssessment::Rates.new(assessment, today: TODAY)

    inside = ZakatAssessment::Nisab.new(assessment, rates: rates).resolve(on: ramadan)
    outside = ZakatAssessment::Nisab.new(assessment, rates: rates).resolve(on: AS_OF)

    assert announcement.reference?
    assert_nil ZakatAssessment::Nisab.publication_for(ramadan)
    assert_equal [ :gold_estimate, BigDecimal("9000"), announcement ], [ inside.kind, inside.amount.round(6), inside.reference ]
    assert_equal [ :gold_estimate, BigDecimal("7000"), nil ], [ outside.kind, outside.amount.round(6), outside.reference ]

    # The day-by-day series takes the same gold price on a Ramadan day: no flat 7,000.
    evaluation = evaluate(fixture_report)
    daily_gold = rates.daily_quotes("XAU", from: ramadan, to: ramadan + 1)
    assert_equal inside.gold_quote, daily_gold.fetch(ramadan)
    assert_equal inside.amount, evaluation.hawl_series.find { |point| point.date == ramadan }.nisab
  end

  test "an official figure set up to be used as the Nisab still applies inside its own season" do
    with_test_publication(7_000, from: Date.new(2026, 2, 23), to: Date.new(2026, 3, 19))
    assessment = ZakatAssessment.create!(user: zakat_user, as_of_date: Date.new(2026, 3, 1))
    rates = ZakatAssessment::Rates.new(assessment, today: TODAY)

    inside = ZakatAssessment::Nisab.new(assessment, rates: rates).resolve(on: Date.new(2026, 3, 1))
    assert_equal [ :published, BigDecimal("7000") ], [ inside.kind, inside.amount ]
  end

  test "without a publication or a gold price the Nisab waits for a dated gold price, with nothing assumed" do
    ZakatRateQuote.create!(provider: PMA, base: "XAU", quote: "JOD", requested_on: AS_OF, status: "not_found", retrieved_at: Time.current)
    ZakatRateQuote.create!(provider: "frankfurter", base: "XAU", quote: "JOD", requested_on: AS_OF, status: "not_found", retrieved_at: Time.current)
    assessment = fixture_report
    evaluation = evaluate(assessment)
    assert_includes evaluation.reasons.map(&:key), :nisab_missing
    assert_nil evaluation.nisab.amount
    assert_equal :review_needed, evaluation.result.verdict
    assert_nil evaluation.result.amount
  end

  test "a backdated entry shows updating until the real sync covers it, then recalculates" do
    with_test_publication(7_000)
    assessment = fixture_report
    add_entry(@jod, date: Date.new(2026, 6, 1), amount: 1_000)
    @jod.sync_later # a sync is queued, not yet run

    assert_equal :updating, evaluate(assessment).result.verdict

    perform_enqueued_jobs(only: SyncJob)
    result = evaluate(assessment).result
    assert_equal BigDecimal("6134.4"), result.cash_total
    assert_equal :below_nisab, result.verdict
  end

  test "multi-currency conversion never makes a stale balance look ready" do
    with_test_publication(1_000)
    assessment = fixture_report
    add_entry(@usd, date: Date.new(2026, 11, 1), amount: 500)
    Sync.where(syncable: @usd).delete_all # nothing coming

    evaluation = evaluate(assessment)
    assert_equal :review_needed, evaluation.result.verdict
    assert_includes evaluation.reasons.map(&:key), :balances_behind
    assert_includes evaluation.stale_accounts, @usd
    line = evaluation.account_lines.find { |l| l.account == @usd }
    assert_equal :balance_not_current, line.reason
    assert_nil line.converted_eligible
    assert_equal BigDecimal("6000"), evaluation.known_cash_total
  end

  test "interest once entered does not block an account that is no longer the user's" do
    with_test_publication(1_000)
    assessment = fixture_report({ share_percent: 40, interest_status: "present", interest_amount: 200 })
    assessment.account_choices.find_by!(account: @usd).update_columns(ownership: "none_mine", share_percent: 0)

    evaluation = evaluate(assessment)
    refute_includes evaluation.reasons.map(&:key), :interest_exceeds_share
    assert_equal BigDecimal("6000"), evaluation.result.cash_total
  end

  # --- Properties and vehicles ---------------------------------------------

  test "a property or vehicle needs a purpose before an amount is shown" do
    with_test_publication(1_000)
    land = zakat_asset("Land", value: 10_000)
    evaluation = evaluate(fixture_report)

    line = evaluation.asset_lines.find { |l| l.account == land }
    assert_equal :purpose_unanswered, line.reason
    assert_includes evaluation.reasons.map(&:key), :purpose_unanswered
    assert_equal :review_needed, evaluation.result.verdict
  end

  test "personal, rental and operating assets are listed but not counted" do
    with_test_publication(1_000)
    assessment = fixture_report
    { "Home" => "personal", "Rented flat" => "rental", "Work van" => "operating" }.each do |name, purpose|
      account = zakat_asset(name, value: 50_000, type: (name == "Work van" ? "Vehicle" : "Property"))
      assessment.account_choices.create!(account: account, included: false, purpose: purpose)
    end
    evaluation = evaluate(assessment)

    assert evaluation.asset_lines.all?(&:excluded?)
    assert_equal BigDecimal("7134.4"), evaluation.result.cash_total
  end

  test "stock held for sale adds the user's share of its dated valuation, converted to JOD" do
    with_test_publication(7_000)
    land = zakat_asset("Land in USD", value: 10_000, currency: "USD")
    Account::ReconciliationManager.new(land).reconcile_balance(balance: 12_000, date: Date.new(2026, 10, 1))
    run_syncs(land)
    assessment = fixture_report
    assessment.account_choices.create!(account: land, included: false, purpose: "trade", share_percent: 25)
    evaluation = evaluate(assessment)
    line = evaluation.asset_lines.find { |l| l.account == land }

    assert line.counted?
    assert_equal BigDecimal("12000"), line.reading.balance
    assert_equal Date.new(2026, 10, 1), line.reading.balance_date
    assert_equal BigDecimal("2127"), line.converted_contribution # 25% × 12,000 USD × 0.709
    assert_equal BigDecimal("9261.4"), evaluation.result.cash_total
    assert_equal BigDecimal("9161.4"), evaluation.result.base
    assert_equal BigDecimal("229.035"), evaluation.result.amount
  end

  test "stock held for sale without a valuation on the date is flagged, never valued at zero" do
    with_test_publication(1_000)
    land = zakat_asset("New land", value: 5_000, opened_on: AS_OF + 1)
    assessment = fixture_report
    assessment.account_choices.create!(account: land, included: false, purpose: "trade", share_percent: 100)
    evaluation = evaluate(assessment)

    assert_includes evaluation.reasons.map(&:key), :missing_valuation
    assert_equal :review_needed, evaluation.result.verdict
  end

  test "stock that became held for sale during the Hawl year keeps the result an estimate" do
    with_test_publication(1_000)
    land = zakat_asset("Land", value: 5_000)
    assessment = fixture_report
    assessment.account_choices.create!(account: land, included: false, purpose: "trade", share_percent: 100,
                                       ownership_effective_on: Date.new(2026, 6, 1))
    result = evaluate(assessment).result

    assert_includes result.conditions, :asset_hawl_unconfirmed
    assert_equal :estimated, result.verdict
  end

  test "another member's property is never part of the user's report" do
    sibling = zakat_user.family.users.create!(email: "sibling@example.com", first_name: "Sib", last_name: "Ling", role: "member",
                                              password: "Password1!", onboarded_at: Time.current)
    theirs = zakat_asset("Their land", value: 9_000, owner: sibling)

    refute_includes ZakatAssessment.eligible_assets_for(zakat_user).pluck(:id), theirs.id
  end

  test "money in transit between two included accounts on the date stops the result" do
    with_test_publication(1_000)
    assessment = fixture_report
    confirmed_transfer(from: @jod, to: zakat_account("Other JOD", opening: 0), amount: 500, out_on: AS_OF - 1, in_on: AS_OF + 1)
    assessment.account_choices.create!(account: Account.find_by(name: "Other JOD"), included: true, share_percent: 100, interest_status: "none")
    run_syncs(@jod, Account.find_by(name: "Other JOD"))

    assert_includes evaluate(assessment).reasons.map(&:key), :transfer_gap
  end

  test "an account another member shares with the user is never part of the user's report" do
    partner = users(:family_member)
    shared = zakat_account("Partner savings", opening: 9_000, owner: partner)
    shared.account_shares.find_or_initialize_by(user: users(:family_admin)).update!(permission: "full_control")

    refute_includes ZakatAssessment.eligible_accounts_for(users(:family_admin)).pluck(:id), shared.id
    refute_includes ZakatAssessment.eligible_accounts_for(zakat_user).pluck(:id), shared.id
  end

  test "coverage and debts confirmed for one date are asked again for another, and only those" do
    with_test_publication(7_000)
    seed_quote("USD", on: AS_OF - 1, rate: "0.709")
    assessment = fixture_report
    assessment.update!(as_of_date: AS_OF - 1)
    keys = evaluate(assessment).reasons.map(&:key)

    assert_includes keys, :coverage_unconfirmed
    assert_includes keys, :debts_unconfirmed
    refute_includes keys, :ownership_unanswered
  end
end

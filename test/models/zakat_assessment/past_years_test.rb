require "test_helper"
require Rails.root.join("test/support/zakat_test_helper").to_s

# Past Hawl years read from the records, each evaluated as of its own
# anniversary: its calculation status (never "nothing due" for want of a
# fact), the debts and rates of that day, and every chain of years.
class ZakatAssessment::PastYearsTest < ActiveSupport::TestCase
  include ZakatTestHelper

  # 23 Jumada al-Akhirah 1446: two Hijri years before AS_OF.
  START = ZakatAssessment::Hijri.new(1446, 6, 23).to_date

  setup do
    setup_zakat_clock
  end

  def cash_from_start(amount = 9_000)
    zakat_account("Cash JOD", opening: amount, opened_on: START, sync: false)
  end

  test "the payment cutoff excludes later dated rows without deleting them" do
    cash = cash_from_start
    report = zakat_report({ cash => "all_mine" })
    earlier = report.payments.create!(hawl_end_on: AS_OF, amount: 20, paid_on: AS_OF)
    later = report.payments.create!(hawl_end_on: AS_OF, amount: 30, paid_on: TODAY)

    review = report.past_years_review(today: TODAY - 1)
    assert_equal TODAY - 1, review.payment_cutoff
    assert_equal [ earlier.id ], review.payments.fetch(AS_OF).map(&:id)
    assert_equal [ earlier.id, later.id ], report.past_years_review(today: TODAY).payments.fetch(AS_OF).map(&:id)
    assert_equal 2, report.payments.count
  end

  test "a missing debt conversion leaves both report and anniversary totals unavailable" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start
    run_syncs(cash)
    report = zakat_report({ cash => "all_mine" })
    debt = report.debt_items.create!(kind: "manual", name: "USD debt", amount: 100, currency: "USD", due_on: AS_OF)

    evaluation = evaluate(report)
    year = evaluation.past_years.first
    assert_nil evaluation.result.debt_total
    assert_nil year.debts_total
    assert_nil year.base
    assert_nil year.due
    assert_includes year.reasons, :rate_missing
    assert_equal BigDecimal("9000"), year.wealth
    assert_equal debt.id, year.debts.sole.item.id
    assert_nil year.debts.sole.converted_owed
  end

  test "every completed year is read from the records, newest first, each with its own status" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start
    add_entry(cash, date: HAWL_START + 30, amount: 1_000)
    run_syncs(cash)
    years = evaluate(zakat_report({ cash => "all_mine" })).past_years

    assert_equal [ AS_OF, HAWL_START ], years.map(&:end_on)
    first, second = years.last, years.first
    assert_equal [ START, BigDecimal("9000"), BigDecimal("7000"), BigDecimal("225") ], [ first.start, first.wealth, first.nisab, first.due ]
    # The records begin on the first year's first day: its Hawl may have begun earlier.
    assert_equal :estimated, first.status
    assert_includes first.reasons, :opening_unknown
    assert_equal [ :due, BigDecimal("200") ], [ second.status, second.due ]
  end

  test "the report, anniversary and saved estimate agree at a half-fils rounding boundary" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start(BigDecimal("9000.02"))
    run_syncs(cash)
    report = zakat_report({ cash => "all_mine" })
    report.debt_items.create!(kind: "manual", name: "Debt", amount: 100, currency: "JOD", due_on: AS_OF)
    confirm_debts(report)
    estimate = report.past_year_estimates.create!(hawl_end_on: AS_OF, wealth: "9000.02", debts: 100, nisab: 7_000, basis: "Statement")

    evaluation = evaluate(report)
    assert_equal Array.new(3, BigDecimal("222.501")), [ evaluation.result.amount, evaluation.past_years.first.due, estimate.due ]

    estimate.update!(debts: 10_000)
    assert_equal [ 0, 0, :below_nisab ], [ estimate.base, estimate.due, estimate.status ]
  end

  test "a year with no Nisab for its last day needs review and has no amount, never nothing due" do
    seed_series("XAU", rate: gold_per_ounce_for(7_000), from: START - 10, to: START + 3) # no gold price after that
    cash = cash_from_start
    run_syncs(cash)
    years = evaluate(zakat_report({ cash => "all_mine" })).past_years

    assert_equal 2, years.size
    years.each do |year|
      assert_equal :needs_review, year.status
      assert_nil year.due
      assert_includes year.reasons, :nisab_missing
    end
  end

  test "a card bill due and unpaid at an earlier anniversary stays in that year after it is paid" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start
    run_syncs(cash)
    card = zakat_card("Visa card")
    add_entry(card, date: Date.new(2025, 11, 2), amount: 100) # billed 5 Nov, due 25 Nov 2025
    add_entry(card, date: Date.new(2026, 1, 10), amount: -100, name: "Card payment") # paid after the anniversary
    run_syncs(card)
    report = zakat_report({ cash => "all_mine" })
    evaluation = evaluate(report)
    first, second = evaluation.past_years.last, evaluation.past_years.first

    assert_equal [ "Visa card" ], first.debts.map { |debt| debt.line.name }
    assert_equal [ BigDecimal("100"), BigDecimal("8900"), BigDecimal("222.5") ], [ first.debts_total, first.base, first.due ]
    assert_empty second.debts
    assert_empty evaluation.debt_lines.select { |line| line.status == :due }
  end

  test "a foreign-currency debt is converted at each anniversary's own rate" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start
    savings = zakat_account("Savings USD", opening: 1_000, currency: "USD", subtype: "savings", opened_on: START)
    run_syncs(cash)
    seed_series("USD", rate: "0.70", from: START - 10, to: Date.new(2026, 6, 1))
    seed_series("USD", rate: "0.72", from: Date.new(2026, 6, 2), to: TODAY)
    seed_quote("USD", on: AS_OF, rate: "0.72")
    report = zakat_report({ cash => "all_mine", savings => "all_mine" })
    report.debt_items.create!(kind: "manual", name: "Loan from a friend", amount: 100, currency: "USD", due_on: START + 100, share_percent: 100)
    years = evaluate(report).past_years

    assert_equal BigDecimal("70"), years.last.debts.sole.converted_owed
    assert_equal BigDecimal("72"), years.first.debts.sole.converted_owed
  end

  test "the report and a completed year use the same manual quote for holdings and debt" do
    with_test_publication(7_000, from: HAWL_START - 10)
    cash = zakat_account("USD cash", opening: 10_000, currency: "USD")
    seed_series("USD", rate: "0.71")
    seed_quote("USD", on: AS_OF, rate: "0.71")
    report = zakat_report({ cash => "all_mine" })
    report.debt_items.create!(kind: "manual", name: "USD debt", amount: 100, currency: "USD", due_on: AS_OF, share_percent: 100)
    report.set_rate_override("USD", rate: BigDecimal("0.80"), on: AS_OF - 5, source_title: "Bank statement",
                             source_url: "https://example.com/statement")
    report.save!
    confirm_debts(report)

    evaluation = evaluate(report)
    year = evaluation.past_years.sole
    assert_equal BigDecimal("198"), evaluation.result.amount
    assert_equal evaluation.result.amount, year.due
    assert_equal BigDecimal("8000"), year.holdings.sole.converted
    assert_equal BigDecimal("80"), year.debts.sole.converted_owed
    assert_equal :estimated, year.status
    refute_predicate evaluation, :hawl_uses_manual_fx?
    refute_includes year.reasons, :hawl_manual_fx
    assert_equal evaluation.account_lines.sole.quote, evaluation.debt_lines.sole.quote
    assert_equal evaluation.quotes_used, year.quotes
    assert_equal [ :override, AS_OF - 5, "Bank statement", "https://example.com/statement" ],
      year.quotes.sole.deconstruct_keys(nil).values_at(:status, :quoted_on, :source_title, :source_url)

    add_entry(cash, date: AS_OF - 1, amount: 100)
    stale = evaluate(report)
    assert_nil stale.hawl_series.last.wealth
    refute stale.past_years.any?(&:amount_known?)
  end

  test "a manual quote can establish an estimated Hawl but expires for later dated valuations" do
    with_test_publication(7_000, from: HAWL_START - 10)
    cash = zakat_account("USD cash", opening: 10_000, currency: "USD", opened_on: HAWL_START - 2)
    add_entry(cash, date: HAWL_START + 6, amount: -1_000)
    run_syncs(cash)
    seed_series("USD", rate: "0.69")
    seed_quote("USD", on: AS_OF, rate: "0.69")
    report = zakat_report({ cash => "all_mine" })
    assert_equal HAWL_START + 6, evaluate(report).hawl_info.start

    report.set_rate_override("USD", rate: BigDecimal("0.72"), on: HAWL_START, source_title: "Bank statement")
    report.save!
    evaluation = evaluate(report)
    wealth_by_day = evaluation.hawl_series.to_h { |point| [ point.date, point.wealth ] }
    assert_equal [ 6_900, 7_200, 7_200, 7_590 ], wealth_by_day.values_at(HAWL_START - 1, HAWL_START, HAWL_START + 5, HAWL_START + 6)
    assert_equal HAWL_START, evaluation.hawl_info.start
    assert_predicate evaluation, :hawl_uses_manual_fx?
    assert_includes evaluation.result.conditions, :hawl_manual_fx

    year = evaluation.past_years.sole
    assert_equal BigDecimal("189.750"), year.due
    assert_equal evaluation.result.amount, year.due
    assert_equal :exact, year.quotes.sole.status
    assert_equal AS_OF, year.quotes.sole.quoted_on
    assert_includes year.reasons, :hawl_manual_fx
  end

  test "a single-date quote refines the report and a past anniversary in the same way" do
    with_test_publication(7_000, from: HAWL_START - 10)
    cash = zakat_account("USD cash", opening: 0, currency: "USD", opened_on: HAWL_START - 1, sync: false)
    add_entry(cash, date: HAWL_START, amount: -10_000)
    run_syncs(cash)
    seed_series("USD", rate: "0.71", from: AS_OF - 400)
    report = zakat_report({ cash => "all_mine" })

    series_report = evaluate(report)
    report.update!(as_of_date: AS_OF + 2)
    series_year = evaluate(report).past_years.sole
    assert_equal AS_OF, series_year.end_on
    assert_equal BigDecimal("177.500"), series_report.result.amount
    assert_equal series_report.result.amount, series_year.due
    assert_equal :estimated, series_report.result.verdict
    assert_equal :estimated, series_year.status
    assert_equal series_report.quotes_used, series_year.quotes
    assert_predicate series_year.quotes.sole, :series?

    travel 1.minute
    published = seed_quote("USD", on: AS_OF, rate: "0.78")
    published_year = evaluate(report).past_years.sole
    report.update!(as_of_date: AS_OF)
    published_report = evaluate(report)
    assert_equal AS_OF, published_year.end_on
    assert_equal BigDecimal("195.000"), published_report.result.amount
    assert_equal published_report.result.amount, published_year.due
    assert_equal :zakat_due, published_report.result.verdict
    assert_equal :due, published_year.status
    assert_equal published_report.quotes_used, published_year.quotes
    refute_predicate published_year.quotes.sole, :series?
    assert_equal [ :exact, PMA, AS_OF, published.retrieved_at ],
      published_year.quotes.sole.deconstruct_keys(nil).values_at(:status, :provider, :quoted_on, :retrieved_at)
  end

  test "a year completed before a later depletion is kept" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start
    add_entry(cash, date: HAWL_START + 30, amount: 9_000) # all gone
    add_entry(cash, date: HAWL_START + 60, amount: -9_000) # back, a new Hawl begins
    run_syncs(cash)
    evaluation = evaluate(zakat_report({ cash => "all_mine" }))

    assert_equal HAWL_START + 60, evaluation.hawl_info.start
    assert_equal [ HAWL_START ], evaluation.past_years.map(&:end_on)
    assert_equal BigDecimal("225"), evaluation.past_years.sole.due
  end

  test "a transfer gap leaves the Hawl unverified without restarting it" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start
    savings = zakat_account("Savings", opening: 0, opened_on: START)
    in_transit = START + 30
    received = in_transit + 2
    confirmed_transfer(from: cash, to: savings, amount: 9_000, out_on: in_transit, in_on: received)
    run_syncs(cash, savings)
    report = zakat_report({ cash => "all_mine", savings => "all_mine" })
    evaluation = evaluate(report)

    reading = report.read_snapshot { |snapshot| ZakatAssessment::CashReader.new(snapshot).snapshot(as_of: in_transit) }
    assert reading.transfer_gap
    assert_nil evaluation.hawl_series.find { |point| point.date == in_transit }.wealth
    assert_equal BigDecimal("9000"), evaluation.hawl_series.find { |point| point.date == received }.wealth
    assert_nil evaluation.hawl_info
    assert_equal [ AS_OF, HAWL_START ], evaluation.past_years.map(&:end_on)
    assert_equal [ HAWL_START, START ], evaluation.past_years.map(&:start)
    evaluation.past_years.each do |year|
      assert_equal :needs_review, year.status
      assert_nil year.due
      assert_includes year.reasons, :records_incomplete
    end

    depleted_on = HAWL_START + 30
    replenished_on = depleted_on + 2
    add_entry(savings, date: depleted_on, amount: 9_000)
    add_entry(savings, date: replenished_on, amount: -9_000)
    run_syncs(savings)

    restarted = evaluate(report)
    assert_equal BigDecimal("0"), restarted.hawl_series.find { |point| point.date == depleted_on }.wealth
    assert_equal replenished_on, restarted.hawl_info.start
    assert_equal [ HAWL_START ], restarted.past_years.map(&:end_on)
    assert_nil restarted.past_years.sole.due
  end

  test "a backdated entry leaves past year figures unverified until balances are rebuilt" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start
    run_syncs(cash)
    report = zakat_report({ cash => "all_mine" })
    assert_equal BigDecimal("225"), evaluate(report).past_years.first.due

    changed_on = AS_OF - 5
    add_entry(cash, date: changed_on, amount: 3_000)
    stale = evaluate(report)

    assert_includes stale.stale_accounts, cash
    assert_nil stale.hawl_series.find { |point| point.date == AS_OF }.wealth
    assert_nil stale.hawl_info
    refute stale.past_years.any?(&:amount_known?)

    run_syncs(cash)
    updated = evaluate(report)
    assert_equal :below_nisab, updated.past_years.first.status
    assert_equal BigDecimal("6000"), updated.past_years.first.wealth
    assert_equal BigDecimal("225"), updated.past_years.last.due
  end

  test "a missing balance row after recorded activity cannot be carried forward into history" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start
    add_entry(cash, date: AS_OF, amount: 1_000)
    run_syncs(cash)
    report = zakat_report({ cash => "all_mine" })

    # Simulate an incomplete materialization with revisions already marked current.
    cash.balances.find_by!(date: AS_OF, currency: "JOD").delete
    evaluation = evaluate(report)

    assert_equal :unreflected_activity, evaluation.account_lines.sole.reason
    assert_nil evaluation.hawl_series.last.wealth
    assert_equal :needs_review, evaluation.past_years.first.status
    assert_nil evaluation.past_years.first.due
    assert_equal BigDecimal("225"), evaluation.past_years.last.due
  end

  test "a balance in a later window still needs a proven earlier opening basis" do
    cash = cash_from_start
    add_entry(cash, date: AS_OF - 1, amount: 1_000)
    run_syncs(cash)
    reader = ZakatAssessment::CashReader.new(zakat_report({ cash => "all_mine" }))
    first_dates = reader.first_recorded_dates([ cash ])

    values = reader.daily_values([ cash ], AS_OF - 1, AS_OF, first_dates: first_dates, stale_accounts: [])
    assert_equal [ BigDecimal("8000"), BigDecimal("8000") ], values.fetch(cash.id).values

    cash.balances.find_by!(date: START, currency: "JOD").delete
    values = reader.daily_values([ cash ], AS_OF - 1, AS_OF, first_dates: first_dates, stale_accounts: [])
    assert_equal [ nil, nil ], values.fetch(cash.id).values
    assert_equal :unproven_basis, reader.read_on(cash, AS_OF).reason
  end

  test "unanswered interest on a later account blocks only the years containing it" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start
    run_syncs(cash)
    later = zakat_account("Later savings", opening: 1_000, opened_on: HAWL_START + 20)
    report = zakat_report({ cash => "all_mine", later => { share_percent: 100, interest_status: "unknown" } })

    evaluation = evaluate(report)
    assert_equal :details_unanswered, evaluation.account_lines.find { |line| line.account == later }.reason
    assert_equal :needs_review, evaluation.past_years.first.status
    assert_nil evaluation.past_years.first.due
    assert_equal BigDecimal("225"), evaluation.past_years.last.due

    report.choice_for(later).update!(interest_status: "none")
    assert_equal BigDecimal("250"), evaluate(report).past_years.first.due
  end

  test "a newly eligible account or an asset with no purpose leaves affected years open" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start
    run_syncs(cash)
    report = zakat_report({ cash => "all_mine" })
    new_account = zakat_account("Undecided cash", opening: 2_000, opened_on: HAWL_START + 20)
    land = zakat_asset("Unclassified land", value: 3_000, opened_on: HAWL_START + 40)

    assert_nil evaluate(report).past_years.first.due
    report.account_choices.create!(account: new_account, included: false)
    assert_nil evaluate(report).past_years.first.due
    land_choice = report.account_choices.create!(account: land, included: false, purpose: "personal", ownership_effective_on: AS_OF + 1)
    assert_nil evaluate(report).past_years.first.due
    land_choice.update!(ownership_effective_on: nil)
    assert_equal BigDecimal("225"), evaluate(report).past_years.first.due
  end

  test "a year in which a grazing herd was held needs review before any amount" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start
    run_syncs(cash)
    report = zakat_report({ cash => "all_mine" })
    herd = ZakatAssessment::NewAsset.new(kind: "sheep_goats", name: "Flock", purpose: "grazing", head_count: 45, value: 9_000,
                                         currency: "JOD", valued_on: START, share_percent: 100)
    herd.assessment = report
    herd.user = zakat_user
    travel 1.second
    perform_enqueued_jobs(only: SyncJob) { assert herd.save, herd.errors.full_messages.to_sentence }

    years = evaluate(report).past_years

    assert_equal 2, years.size
    years.each do |year|
      assert_equal [ :needs_review, nil ], [ year.status, year.due ]
      assert_includes year.reasons, :asset_review
    end
  end

  test "the Hawl starts when eligible cash, without its bank interest, reaches Nisab, and says the interest timing needs review" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start(8_000) # 2,000 of it is interest: 6,000 is the owner's, below Nisab
    add_entry(cash, date: START + 40, amount: -1_500) # 7,500 of the owner's: Nisab reached
    run_syncs(cash)
    report = zakat_report({ cash => { share_percent: 100, interest_status: "present", interest_amount: 2_000 } })
    evaluation = evaluate(report)

    assert_equal START + 40, evaluation.hawl_info.start
    assert_includes evaluation.send(:conditions), :interest_history_unknown
    year = evaluation.past_years.last
    assert_equal [ START + 40, BigDecimal("7500") ], [ year.start, year.wealth ]
    assert_equal BigDecimal("7500"), year.holdings.sole.native
    assert_includes year.reasons, :interest_history_unknown
    assert_equal :estimated, year.status
  end

  test "a corrected completion date is the year's end in past years: it first appears on the corrected day" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start
    run_syncs(cash)
    report = zakat_report({ cash => "all_mine" }, as_of: HAWL_START)
    assert_equal [ HAWL_START ], evaluate(report).past_years.map(&:end_on)

    report.update!(hawl_start_date: START, hawl_due_date: HAWL_START + 1) # local sighting: one day later
    assert_empty evaluate(report).past_years
    assert_equal :in_progress, evaluate(report).result.hawl.status
    report.update!(as_of_date: HAWL_START + 1)
    evaluation = evaluate(report)
    assert_equal [ HAWL_START + 1 ], evaluation.past_years.map(&:end_on)
    assert_equal [ HAWL_START + 1, :complete ], [ evaluation.hawl_info.due, evaluation.result.hawl.status ]
  end

  test "a Hawl that begins right after days the records cannot value has an unknown opening, not a zero" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start
    run_syncs(cash)
    report = zakat_report({ cash => { share_percent: 100, ownership_effective_on: HAWL_START } })

    year = evaluate(report).past_years.sole

    assert_equal [ HAWL_START, AS_OF ], [ year.start, year.end_on ]
    assert_includes year.reasons, :opening_unknown
    assert_equal :estimated, year.status
  end
end

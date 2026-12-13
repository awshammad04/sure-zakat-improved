require "test_helper"
require Rails.root.join("test/support/zakat_test_helper").to_s

# Debts due on the date, read from the user's own liabilities in Sure, and the
# Hijri Hawl taken from the dates Sure records money entering the accounts
# (spec §6, §8).
class ZakatAssessment::DebtsAndHawlTest < ActiveSupport::TestCase
  include ZakatTestHelper

  setup do
    setup_zakat_clock
    with_test_publication(7_000)
    @cash = zakat_account("Cash JOD", opening: 9_000)
  end

  def report(**options)
    zakat_report({ @cash => "all_mine" }, **options)
  end

  def debt_line(evaluation, account)
    evaluation.debt_lines.find { |line| line.account == account }
  end

  # --- Debts --------------------------------------------------------------

  test "a card bill due and unpaid on the date is suggested from Sure with its due date" do
    card = zakat_card("Visa")
    add_entry(card, date: Date.new(2026, 10, 20), amount: 100) # billed 5 Nov, due 25 Nov
    run_syncs(card)
    evaluation = evaluate(report)
    line = debt_line(evaluation, card)

    assert_equal :due, line.status
    assert_equal :record, line.kind
    assert_equal BigDecimal("100"), line.amount
    assert_equal Date.new(2026, 11, 25), line.due_on
    assert_equal BigDecimal("8900"), evaluation.result.base
  end

  test "a bill not yet due, a paid bill and a partly paid bill are each read for the date" do
    card = zakat_card("Visa", close_day: 1, due_day: 20)
    add_entry(card, date: Date.new(2026, 11, 15), amount: 300) # billed 1 Dec, due 20 Dec
    run_syncs(card)
    assert_equal :not_due, debt_line(evaluate(report), card).status

    add_entry(card, date: Date.new(2026, 10, 10), amount: 200)   # billed 1 Nov, due 20 Nov
    add_entry(card, date: Date.new(2026, 11, 18), amount: -200)  # paid before the due date
    run_syncs(card)
    line = debt_line(evaluate(report(as_of: Date.new(2026, 11, 25))), card)
    assert_equal :paid, line.status

    add_entry(card, date: Date.new(2026, 11, 21), amount: 0.01) # keep the card syncing; no effect on the bill
    card2 = zakat_card("Mastercard")
    add_entry(card2, date: Date.new(2026, 10, 20), amount: 400) # billed 5 Nov, due 25 Nov
    add_entry(card2, date: Date.new(2026, 11, 10), amount: -150) # partly paid
    run_syncs(card, card2)
    partial = debt_line(evaluate(report), card2)
    assert_equal :due, partial.status
    assert_equal BigDecimal("250"), partial.amount
  end

  test "a payment after the date does not reduce what was due on it" do
    card = zakat_card("Visa")
    add_entry(card, date: Date.new(2026, 10, 20), amount: 100)
    add_entry(card, date: AS_OF + 2, amount: -100)
    run_syncs(card)

    assert_equal BigDecimal("100"), debt_line(evaluate(report), card).amount
  end

  test "excluding or correcting a suggestion is kept for that bill, and a correction counts as the user's figure" do
    card = zakat_card("Visa")
    add_entry(card, date: Date.new(2026, 10, 20), amount: 100)
    run_syncs(card)
    assessment = report
    item = assessment.debt_items.create!(kind: "record", account: card, due_on: Date.new(2026, 11, 25), included: false)

    assert_equal :excluded, debt_line(evaluate(assessment), card).status
    assert_equal BigDecimal("9000"), evaluate(assessment.tap { |a| confirm_debts(a) }).result.base

    item.update!(included: true, amount: 60, share_percent: 50)
    line = debt_line(evaluate(assessment), card)
    assert_equal :corrected, line.kind
    assert_equal BigDecimal("30"), line.owed
  end

  test "a changed debt asks for the debts confirmation again, and nothing else" do
    card = zakat_card("Visa")
    add_entry(card, date: Date.new(2026, 10, 20), amount: 100)
    run_syncs(card)
    assessment = report
    assert evaluate(assessment).debts_confirmed?

    add_entry(card, date: Date.new(2026, 11, 20), amount: -40)
    run_syncs(card)
    evaluation = evaluate(assessment)
    assert_equal [ :debts_changed ], evaluation.reasons.map(&:key)
  end

  test "a loan waits for the user: its balance is never deducted, only an installment they say was due" do
    loan = zakat_loan("Car loan", balance: 12_000)
    run_syncs(loan)
    assessment = report(debts: false)
    evaluation = evaluate(assessment)

    assert_equal :review, debt_line(evaluation, loan).status
    assert_includes evaluation.reasons.map(&:key), :debt_review
    assert_nil evaluation.result.base

    assessment.debt_items.create!(kind: "record", account: loan, due_on: AS_OF, amount: 250)
    confirm_debts(assessment)
    evaluation = evaluate(assessment)
    assert_equal :resolved, debt_line(evaluation, loan).kind
    assert_equal BigDecimal("8750"), evaluation.result.base
  end

  test "a debt the user adds in another currency is converted on the date, at their share" do
    seed_quote("USD", on: AS_OF, rate: "0.709")
    assessment = report(debts: false)
    assessment.debt_items.create!(kind: "manual", name: "Loan from a friend", amount: 1_000, currency: "USD", due_on: AS_OF - 10, share_percent: 50)
    confirm_debts(assessment)

    assert_equal BigDecimal("354.5"), evaluate(assessment).result.debt_total
  end

  test "a debt added for a later date is rejected" do
    assessment = report
    item = assessment.debt_items.build(kind: "manual", name: "Next month's rent", amount: 100, currency: "JOD", due_on: AS_OF + 1)

    refute item.valid?
    assert item.errors.added?(:due_on, :after_assessment)
  end

  test "a manual debt counts from its due date without changing the pre-debt Hawl evidence" do
    assessment = report
    debt_on = AS_OF - 4
    assessment.debt_items.create!(kind: "manual", name: "Loan from a friend", amount: 500, currency: "JOD", due_on: debt_on, share_percent: 100)
    confirm_debts(assessment)
    evaluation = evaluate(assessment)

    assert_equal BigDecimal("500"), evaluation.result.debt_total
    series = evaluation.hawl_series.index_by(&:date)
    assert_equal [ BigDecimal("9000") ] * 3, [ series[debt_on - 1].wealth, series[debt_on].wealth, series[AS_OF].wealth ]
    assert_equal HAWL_START, evaluation.hawl.start_date
    assert_equal BigDecimal("8500"), evaluation.result.base

    assessment.update!(as_of_date: debt_on)
    confirm_debts(assessment)
    assert_equal BigDecimal("500"), evaluate(assessment).result.debt_total

    assessment.update!(as_of_date: debt_on - 1)
    confirm_debts(assessment)
    assert_equal BigDecimal("0"), evaluate(assessment).result.debt_total
  end

  test "debts of another member are never read into the user's report" do
    member_card = zakat_card("Member's card", owner: users(:family_member))
    shared = zakat_card("Shared card")
    add_entry(member_card, date: Date.new(2026, 10, 20), amount: 500)
    run_syncs(member_card, shared)

    assert_nil debt_line(evaluate(report), member_card)
  end

  test "a card bill paid on the statement close day is not deducted again" do
    card = zakat_card("Visa", close_day: 5, due_day: 25)
    add_entry(card, date: Date.new(2026, 9, 20), amount: 300)   # billed 5 Oct, due 25 Oct
    add_entry(card, date: Date.new(2026, 11, 5), amount: -300)  # paid on the next close day
    add_entry(card, date: Date.new(2026, 10, 20), amount: 50)   # billed 5 Nov, due 25 Nov
    run_syncs(card)
    line = debt_line(evaluate(report(as_of: Date.new(2026, 11, 10))), card)

    assert_equal :not_due, line.status
  end

  # --- Hawl, from the records ---------------------------------------------

  test "the Hawl starts on the first recorded day the money is at Nisab and completes one Hijri year later" do
    evaluation = evaluate(report)
    info = evaluation.hawl_info

    assert_equal HAWL_START, info.start
    assert_equal :first_record, info.start_kind
    assert_equal AS_OF, info.due
    assert_equal :complete, evaluation.result.hawl.status
    assert_equal :zakat_due, evaluation.result.verdict

    assert_equal :hawl_in_progress, evaluate(report(as_of: AS_OF - 1)).result.verdict
    after = evaluate(report(as_of: AS_OF + 2)).result
    assert_equal :past_due, after.hawl.status
    assert_equal :estimated, after.verdict
  end

  test "money counts from the date it entered the account, even when it is recorded later" do
    small = zakat_account("Small JOD", opening: 1_000, opened_on: Date.new(2025, 11, 1))
    assessment = zakat_report({ small => "all_mine", @cash => { included: false } })
    assert_nil evaluate(assessment).hawl_info

    # Recorded today, dated 20 Nov 2025: the Hawl starts that day.
    add_entry(small, date: Date.new(2025, 11, 20), amount: -8_000, name: "Deposit recorded late")
    run_syncs(small)
    info = evaluate(assessment).hawl_info

    assert_equal Date.new(2025, 11, 20), info.start
    assert_equal :reached, info.start_kind
    assert_equal assessment.hijri_anniversary(Date.new(2025, 11, 20)), info.calculated_due
  end

  test "a dip below Nisab with money left does not reset the Hawl" do
    add_entry(@cash, date: Date.new(2026, 5, 1), amount: 8_500) # 500 left
    add_entry(@cash, date: Date.new(2026, 9, 1), amount: -8_000)
    run_syncs(@cash)
    evaluation = evaluate(report)

    assert_equal HAWL_START, evaluation.hawl_info.start
    assert_equal :complete, evaluation.result.hawl.status
  end

  test "the records the Hawl is read from are kept day by day for the chart, with each day's Nisab" do
    add_entry(@cash, date: Date.new(2026, 5, 1), amount: 8_500) # 500 left
    run_syncs(@cash)
    series = evaluate(report).hawl_series

    assert_equal (HAWL_START..AS_OF).to_a, series.map(&:date)
    first = series.first
    assert_equal BigDecimal("9000"), first.wealth
    assert_equal BigDecimal("7000"), first.nisab
    refute first.below_nisab?

    dip = series.find { |point| point.date == Date.new(2026, 5, 1) }
    assert_equal BigDecimal("500"), dip.wealth
    assert dip.below_nisab?
  end

  test "when the money is all gone, a new Hawl starts the day it reaches Nisab again" do
    add_entry(@cash, date: Date.new(2026, 5, 1), amount: 9_000)  # all gone
    add_entry(@cash, date: Date.new(2026, 6, 1), amount: -9_500) # back above Nisab
    run_syncs(@cash)
    evaluation = evaluate(report)

    assert_equal Date.new(2026, 6, 1), evaluation.hawl_info.start
    assert_equal :in_progress, evaluation.result.hawl.status
    assert_equal :hawl_in_progress, evaluation.result.verdict
  end

  test "an account opened later counts from its own first balance, not before" do
    later = zakat_account("Later JOD", opening: 4_000, opened_on: Date.new(2026, 3, 1))
    small = zakat_account("Small JOD", opening: 4_000)
    assessment = zakat_report({ small => "all_mine", later => "all_mine", @cash => { included: false } })

    assert_equal Date.new(2026, 3, 1), evaluate(assessment).hawl_info.start
  end

  test "stock held for sale counts toward reaching Nisab from the day it is held for sale" do
    small = zakat_account("Small JOD", opening: 3_000)
    land = zakat_asset("Land", value: 6_000, opened_on: HAWL_START)
    assessment = zakat_report({ small => "all_mine", @cash => { included: false } })
    assessment.account_choices.create!(account: land, included: false, purpose: "trade", share_percent: 100,
                                       ownership_effective_on: Date.new(2026, 2, 1))
    evaluation = evaluate(assessment)

    assert_equal Date.new(2026, 2, 1), evaluation.hawl_info.start
    assert_equal BigDecimal("9000"), evaluation.result.cash_total
  end

  test "a later change to ending cash recomputes without moving the Hawl" do
    assessment = report
    add_entry(@cash, date: AS_OF - 1, amount: 1_000)
    run_syncs(@cash)
    result = evaluate(assessment).result

    assert_equal :complete, result.hawl.status
    assert_equal BigDecimal("8000"), result.base
  end

  test "a local Hijri correction moves the Hijri dates shown; a corrected completion date applies to its own Hawl year" do
    assessment = report
    assessment.update!(hijri_offset_days: -1)
    assert_equal 22, assessment.hijri(HAWL_START).day
    assert_equal AS_OF, evaluate(assessment).hawl_info.due

    assessment.update!(hawl_start_date: HAWL_START, hawl_due_date: AS_OF + 1)
    evaluation = evaluate(assessment)
    assert evaluation.hawl_info.corrected
    assert_equal :hawl_in_progress, evaluation.result.verdict

    assessment.update!(hawl_start_date: HAWL_START + 3)
    refute evaluate(assessment).hawl_info.corrected
  end

  test "the Hawl waits for day-by-day prices before it is worked out" do
    ZakatAssessment::Rates.unstub(:series_requests)
    evaluation = evaluate(report)

    assert_equal :pending, evaluation.rate_series_status
    request = evaluation.rate_series_to_fetch.sole
    assert_equal [ "XAU", HAWL_START, AS_OF ], [ request.base, request.from, request.to ]
    assert_equal :updating, evaluation.result.verdict

    seed_series("XAU", rate: gold_per_ounce_for(7_000))
    ZakatAssessment::Rates.record_series_result(request, 1)
    assert_equal :ready, evaluate(report).rate_series_status
    assert_empty evaluate(report).rate_series_to_fetch
  end

  test "a failed series extension leaves covered years calculable and later days unknown" do
    assessment = report(as_of: AS_OF + 1)
    seed_series("XAU", rate: gold_per_ounce_for(7_000), from: HAWL_START, to: AS_OF)
    ZakatAssessment::Rates.unstub(:series_requests)
    covered = ZakatAssessment::Rates.series_requests([ "XAU" ], from: HAWL_START, to: AS_OF).sole
    ZakatAssessment::Rates.record_series_result(covered, 1)
    extended = evaluate(assessment).rate_series_to_fetch.sole
    ZakatAssessment::Rates.record_series_result(extended, nil)

    evaluation = evaluate(assessment)
    assert_equal :unavailable, evaluation.rate_series_status
    assert_empty evaluation.rate_series_to_fetch
    assert_equal [ AS_OF, BigDecimal("225") ], [ evaluation.past_years.sole.end_on, evaluation.past_years.sole.due ]
    assert_nil evaluation.hawl_series.last.wealth
    assert evaluation.unverified_history_through?(AS_OF + 1)
  end

  test "the Hawl uses that day's Nisab, from gold where no publication covers the day" do
    ZakatAssessment::Nisab.unstub(:publications)
    ZakatAssessment::Nisab.stubs(:publications).returns([])
    seed_series("XAU", rate: gold_per_ounce_for(9_500), from: HAWL_START - 60, to: Date.new(2026, 1, 31))
    seed_series("XAU", rate: gold_per_ounce_for(8_000), from: Date.new(2026, 2, 1), to: TODAY)
    seed_quote("XAU", on: AS_OF, rate: gold_per_ounce_for(8_000))

    assert_equal Date.new(2026, 2, 1), evaluate(report).hawl_info.start
  end
end

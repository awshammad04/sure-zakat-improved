require "test_helper"
require Rails.root.join("test/support/zakat_test_helper").to_s

class ZakatAssessment::CurrencyTest < ActiveSupport::TestCase
  include ZakatTestHelper

  setup { setup_zakat_clock }

  test "a USD assessment uses dated debt rates and gold evidence on the report and its anniversary" do
    zakat_user.family.update!(currency: "USD")
    cash = zakat_account("USD savings", opening: 12_000, currency: "USD")
    report = zakat_report({ cash => "all_mine" }, as_of: AS_OF)
    report.debt_items.create!(kind: "manual", name: "JOD debt", amount: 100, currency: "JOD", due_on: AS_OF)
    report.confirm_debts!(evaluate(report).debts_fingerprint)
    seed_gold_for_nisab(7_000)
    seed_series("JOD", target: "USD", rate: "1.4")
    seed_quote("JOD", target: "USD", on: AS_OF, rate: "1.4")

    evaluation = evaluate(report)
    assert_equal "USD", report.calculation_currency
    assert_equal BigDecimal("11860"), evaluation.result.base
    assert_equal BigDecimal("296.50"), evaluation.result.amount
    assert_equal :estimated, evaluation.result.verdict
    assert_equal "JOD", evaluation.nisab.gold_quote.target
    assert_equal %w[JOD USD], [ evaluation.nisab.conversion_quote.base, evaluation.nisab.conversion_quote.target ]
    assert_equal evaluation.result.amount, evaluation.past_years.sole.due
    assert_equal evaluation.nisab.amount, evaluation.past_years.sole.nisab

    report.set_rate_override("JOD", rate: "2", on: AS_OF, source_title: "Statement")
    report.save!
    overridden = evaluate(report)
    assert_equal "USD", report.rate_overrides.dig("JOD", "quote")
    assert_equal BigDecimal("11800"), overridden.result.base
    assert_equal evaluation.nisab.amount, overridden.nisab.amount
    assert_equal :override, overridden.debt_lines.sole.quote.status
    assert_equal :exact, overridden.nisab.conversion_quote.status
    assert_equal overridden.result.amount, overridden.past_years.sole.due

    report.update!(as_of_date: AS_OF + 1)
    seed_gold_for_nisab(7_000, on: AS_OF + 1)
    seed_quote("JOD", target: "USD", on: AS_OF + 1, rate: "1.5")
    later = evaluate(report)
    assert_equal BigDecimal("10500"), later.nisab.amount.round(6)
    assert_equal overridden.nisab.amount, later.past_years.sole.nisab
    assert_equal overridden.result.amount, later.past_years.sole.due
  end

  test "a manual override cannot substitute for missing gold conversion evidence" do
    zakat_user.family.update!(currency: "USD")
    cash = zakat_account("USD savings", opening: 12_000, currency: "USD")
    report = zakat_report({ cash => "all_mine" }, as_of: AS_OF)
    seed_gold_for_nisab(7_000)
    report.set_rate_override("JOD", rate: "1.4", on: AS_OF, source_title: "Statement")
    report.save!

    evaluation = evaluate(report)
    assert_nil evaluation.nisab.amount
    assert_nil evaluation.result.amount
    assert_equal :pending, evaluation.nisab.conversion_quote.status
    assert_includes evaluation.missing_quotes, [ "JOD", AS_OF, "USD" ]
    assert_nil evaluation.hawl_info
  end

  test "changing the family preference never redenominates a saved assessment or its rows" do
    report = zakat_report({}, as_of: AS_OF)
    estimate = report.past_year_estimates.create!(hawl_end_on: AS_OF, wealth: "8000.02", debts: 100, nisab: 7_000, basis: "JOD statement")
    payment = report.payments.create!(hawl_end_on: AS_OF, amount: "50.001", paid_on: TODAY)
    zakat_user.family.update!(currency: "USD")
    seed_quote("JOD", target: "USD", on: AS_OF, rate: "1.4")

    evaluation = report.past_years_review.evaluation
    assert_equal "JOD", evaluation.currency
    assert_equal "USD", evaluation.preferred_currency
    assert_equal BigDecimal("276.5014"), evaluation.preferred_quote(AS_OF).convert(estimate.reload.due)
    assert_equal [ BigDecimal("50.001"), "JOD", AS_OF, TODAY ],
      [ payment.reload.amount, payment.currency, payment.hawl_end_on, payment.paid_on ]
    assert_equal [ BigDecimal("8000.02"), "JOD", "JOD statement" ], [ estimate.wealth, estimate.currency, estimate.basis ]
    refute report.payments.build(currency: "USD", hawl_end_on: AS_OF, amount: 50, paid_on: TODAY).valid?
  end

  test "JPY assessment rounds once to whole yen and enforces payment precision" do
    zakat_user.family.update!(currency: "JPY")
    cash = zakat_account("Yen savings", opening: 1_250_020, currency: "JPY")
    report = zakat_report({ cash => "all_mine" }, as_of: AS_OF)
    seed_gold_for_nisab(7_000)
    seed_series("JOD", target: "JPY", rate: "160")
    seed_quote("JOD", target: "JPY", on: AS_OF, rate: "160")

    result = evaluate(report).result
    assert_equal "JPY", result.currency
    assert_equal BigDecimal("31251"), result.amount
    refute report.payments.build(hawl_end_on: AS_OF, amount: "11.25", paid_on: TODAY).valid?
    assert_equal "JPY", report.payments.create!(hawl_end_on: AS_OF, amount: 11, paid_on: TODAY).currency
    assert_equal BigDecimal("0.11"), ZakatAssessment::Policy.amount_for(BigDecimal("4.20"), currency: "USD")
    assert_equal BigDecimal("0.101"), ZakatAssessment::Policy.amount_for(BigDecimal("4.02"), currency: "JOD")
  end

  test "a saved manual metal price is converted from its recorded denomination" do
    zakat_user.family.update!(currency: "USD")
    cash = zakat_account("USD savings", opening: 12_000, currency: "USD")
    metal = zakat_asset("Silver", value: 150, type: "OtherAsset", currency: "USD")
    report = zakat_report({ cash => "all_mine" }, as_of: AS_OF)
    choice = report.account_choices.create!(account: metal, asset_kind: "silver", purpose: "saving", included: false,
      share_percent: 100, metal_grams: 100, metal_purity: 1, metal_price_per_gram: "0.5", metal_price_currency: "JOD",
      metal_price_on: HAWL_START)
    seed_gold_for_nisab(7_000)
    seed_series("JOD", target: "USD", rate: "1.4")
    seed_quote("JOD", target: "USD", on: AS_OF, rate: "1.4")

    evaluation = evaluate(report)
    line = evaluation.asset_lines.sole
    assert_equal [ BigDecimal("70"), "JOD", "USD" ], [ line.converted_contribution, line.quote.base, line.quote.target ]
    assert_equal [ BigDecimal("0.5"), "JOD" ], [ choice.reload.metal_price_per_gram, choice.metal_price_currency ]
    assert_equal BigDecimal("70"), evaluation.past_years.sole.holdings.find { |holding| holding.account == metal }.converted
  end

  test "historical coverage and retries are isolated by the directed pair" do
    ZakatAssessment::Rates.unstub(:series_requests)
    pairs = [ [ "JOD", "USD" ], [ "JOD", "JPY" ] ]
    requests = -> { ZakatAssessment::Rates.series_requests(pairs, from: HAWL_START, to: AS_OF) }
    usd, jpy = requests.call
    seed_series("JOD", target: "USD", rate: "1.4", from: HAWL_START)
    ZakatAssessment::Rates.record_series_result(usd, 1)
    ZakatAssessment::Rates.record_series_result(jpy, nil)
    assert_equal %i[ready unavailable], requests.call.map(&:status)
  end
end

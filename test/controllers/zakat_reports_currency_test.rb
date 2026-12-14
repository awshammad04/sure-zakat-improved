require "test_helper"
require Rails.root.join("test/support/zakat_test_helper").to_s

class ZakatReportsCurrencyTest < ActionDispatch::IntegrationTest
  include ZakatTestHelper

  setup do
    setup_zakat_clock
    sign_in zakat_user
  end

  test "a first visit persists the family currency and uses it even after the preference changes" do
    zakat_user.family.update!(currency: "JPY")
    get zakat_report_path
    assert_response :success
    report = zakat_user.reload.zakat_assessment
    assert_equal "JPY", report.calculation_currency

    zakat_user.family.update!(currency: "USD")
    get zakat_report_path
    assert_response :success
    assert_equal "JPY", report.reload.calculation_currency

    zakat_user.family.update!(currency: "BTC")
    get zakat_report_path
    assert_response :success
    assert_equal "JPY", report.reload.calculation_currency
    assert_select "[data-testid=zakat-currency-fallback]", count: 0
  end

  test "an unsupported family currency explains the JOD fallback on the report and in Past Years" do
    zakat_user.family.update!(currency: "BTC")

    get zakat_report_path
    assert_response :success
    report = zakat_user.reload.zakat_assessment
    assert_equal "JOD", report.calculation_currency
    assert_select "[data-testid=zakat-currency-fallback]", text: /BTC.*national currencies.*up to 3 decimal places.*JOD is the fallback/

    get zakat_report_past_years_path
    assert_response :success
    assert_select "[data-testid=zakat-currency-fallback]", text: /BTC.*JOD is the fallback/

    zakat_user.family.update!(currency: "USD")
    get zakat_report_path
    assert_response :success
    assert_equal "JOD", report.reload.calculation_currency
    assert_select "[data-testid=zakat-currency-fallback]", count: 0
  end

  test "a preserved JOD report and its anniversary use their own dated preferred equivalents" do
    cash = zakat_account("Cash JOD", opening: 8_000)
    report = zakat_report({ cash => "all_mine" }, as_of: AS_OF + 1)
    seed_gold_for_nisab(7_000, on: AS_OF + 1)
    seed_quote("XAU", on: AS_OF, rate: gold_per_ounce_for(7_000))
    payment = report.payments.create!(hawl_end_on: AS_OF, paid_on: TODAY, amount: "50.125")
    zakat_user.family.update!(currency: "USD")
    seed_quote("JOD", target: "USD", on: AS_OF, rate: "1.40")
    seed_quote("JOD", target: "USD", on: AS_OF + 1, rate: "1.50")

    get zakat_report_path
    assert_response :success
    assert_select "[data-testid=zakat-amount]", text: /200\.000 JOD/
    assert_select "[data-testid=zakat-preferred-amount]", text: /300\.00 USD as of 5 December 2026/

    get zakat_report_past_years_path(year: AS_OF.iso8601)
    assert_response :success
    assert_select "[data-testid=zakat-past-year-due]", text: /200\.000 JOD/
    assert_select "[data-testid=zakat-preferred-amount]", text: /280\.00 USD as of 4 December 2026/
    assert_select "[data-testid=zakat-payment-totals]", text: /50\.125 JOD/
    assert_equal "JOD", payment.reload.currency

    zakat_user.family.update!(currency: "JPY")
    get zakat_report_path
    assert_response :success
    assert_select "[data-testid=zakat-amount]", text: /200\.000 JOD/
    assert_select "[data-testid=zakat-preferred-amount]", text: /JPY equivalent unavailable/
  end

  test "a yen report uses whole yen in the result chart data and payment form" do
    zakat_user.family.update!(currency: "JPY")
    cash = zakat_account("Cash JPY", opening: 1_250_020, currency: "JPY")
    zakat_report({ cash => "all_mine" }, as_of: AS_OF)
    seed_gold_for_nisab(7_000)
    seed_series("JOD", target: "JPY", rate: "160")
    seed_quote("JOD", target: "JPY", on: AS_OF, rate: "160")

    get zakat_report_path
    assert_response :success
    assert_select "[data-testid=zakat-amount]", text: /31,251 JPY/
    node = Nokogiri::HTML(response.body).at_css("[data-zakat-hawl-chart-data-value]")
    assert_equal [ "JPY", 0 ], JSON.parse(node["data-zakat-hawl-chart-data-value"]).values_at("currency", "precision")

    get zakat_report_past_years_path
    assert_response :success
    assert_select "[data-testid=zakat-past-year-due]", text: /31,251 JPY/
    assert_select "[data-testid=zakat-payment-form] label", text: /Amount \(JPY\)/
  end
end

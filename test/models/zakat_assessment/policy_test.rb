require "test_helper"

# The calculation and result states on their own (spec §11–§12), with JOD
# amounts already converted. Database-free.
class ZakatAssessment::PolicyTest < ActiveSupport::TestCase
  Hawl = ZakatAssessment::Policy::Hawl
  AS_OF = Date.new(2026, 12, 4)

  def result(**overrides)
    input = {
      as_of: AS_OF, currency: "JOD", data_status: :ready,
      cash_total: BigDecimal("7134.4"), debt_total: BigDecimal("100"),
      blocking: [], conditions: [],
      nisab_amount: BigDecimal("7000"), nisab_estimated: false,
      hawl: Hawl.new(status: :complete, start_date: Date.new(2025, 12, 14), due_date: AS_OF)
    }.merge(overrides)
    ZakatAssessment::Policy.new(ZakatAssessment::Policy::Input.new(**input)).result
  end

  test "the arithmetic fixture: 7,134.400 − 100.000 = 7,034.400 above 7,000.000 gives 175.860 JOD" do
    result = result()

    assert_equal :zakat_due, result.verdict
    assert_equal BigDecimal("7034.4"), result.base
    assert_equal :above, result.comparison
    assert_equal BigDecimal("175.86"), result.amount
    assert_equal "JOD", result.currency
  end

  test "a base exactly at Nisab meets it" do
    result = result(cash_total: BigDecimal("7100"), debt_total: BigDecimal("100"))

    assert_equal :at, result.comparison
    assert_equal :zakat_due, result.verdict
    assert_equal BigDecimal("175"), result.amount
  end

  test "just below Nisab is below, compared unrounded" do
    result = result(cash_total: BigDecimal("7099.9999"), debt_total: BigDecimal("100"))

    assert_equal :below, result.comparison
    assert_equal :below_nisab, result.verdict
    assert_nil result.amount
  end

  test "an estimated threshold makes a due amount an estimate, never a definite due" do
    result = result(nisab_estimated: true)

    assert_equal :estimated, result.verdict
    assert_equal BigDecimal("175.86"), result.amount
    assert_includes result.conditions, :nisab_estimated
  end

  test "below an estimated threshold is still below Nisab, with the threshold marked estimated" do
    result = result(cash_total: BigDecimal("5000"), nisab_estimated: true)

    assert_equal :below_nisab, result.verdict
    assert result.nisab_estimated
  end

  test "an estimated rate makes the result an estimate" do
    result = result(conditions: [ :rate_estimated ])

    assert_equal :estimated, result.verdict
    assert_includes result.conditions, :rate_estimated
  end

  test "the Hawl in progress shows no amount" do
    result = result(hawl: Hawl.new(status: :in_progress, start_date: Date.new(2026, 1, 1), due_date: Date.new(2026, 12, 21)))

    assert_equal :hawl_in_progress, result.verdict
    assert_nil result.amount
  end

  test "a date after the Hawl completed is an estimate pointing to the due date" do
    result = result(hawl: Hawl.new(status: :past_due, start_date: Date.new(2025, 12, 1), due_date: Date.new(2026, 11, 20)))

    assert_equal :estimated, result.verdict
    assert_includes result.conditions, :hawl_past_due
  end

  test "an unknown or unconfirmed Hawl keeps the figure conditional" do
    assert_includes result(hawl: Hawl.unknown).conditions, :hawl_unknown
    assert_includes result(hawl: Hawl.new(status: :needs_confirmation, start_date: AS_OF - 300, due_date: AS_OF)).conditions,
                    :hawl_needs_confirmation
  end

  test "anything missing is review needed and shows no amount" do
    result = result(blocking: [ :ownership_unknown ])

    assert_equal :review_needed, result.verdict
    assert_nil result.amount
    assert_nil result.base
    assert_equal :unavailable, result.comparison
    assert_includes result.blocking, :ownership_unknown
  end

  test "unknown cash, debts or threshold never become zero" do
    assert_includes result(cash_total: nil).blocking, :cash_unverified
    assert_includes result(debt_total: nil).blocking, :debts_unverified
    assert_includes result(nisab_amount: nil).blocking, :nisab_missing
  end

  test "updating balances or rates takes precedence over everything" do
    result = result(data_status: :updating, blocking: [ :ownership_unknown ])

    assert_equal :updating, result.verdict
    assert_nil result.amount
  end

  test "debt larger than cash leaves a base of zero, below Nisab" do
    result = result(cash_total: BigDecimal("500"), debt_total: BigDecimal("900"))

    assert_equal BigDecimal("0"), result.base
    assert_equal :below_nisab, result.verdict
  end

  test "Zakat is rounded once, half up, to three decimals for JOD" do
    # 7,000.02 × 2.5% = 175.0005 → 175.001
    result = result(cash_total: BigDecimal("7100.02"), debt_total: BigDecimal("100"))

    assert_equal BigDecimal("175.001"), result.amount
  end
end

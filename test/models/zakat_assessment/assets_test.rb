require "test_helper"
require Rails.root.join("test/support/zakat_test_helper").to_s

# Assets added from the report's picker: gold and silver by weight, purity
# and purpose against their rulings and thresholds, livestock by purpose, and
# each one an account in Sure.
class ZakatAssessment::AssetsTest < ActiveSupport::TestCase
  include ZakatTestHelper

  GOLD_PER_GRAM = BigDecimal("7000") / 85

  setup do
    setup_zakat_clock
    seed_gold_for_nisab(7_000)
    @cash = zakat_account("Cash JOD", opening: 9_000)
    @report = zakat_report({ @cash => "all_mine" })
  end

  def add(kind, **attributes)
    asset = ZakatAssessment::NewAsset.new({ kind: kind, name: "#{kind} asset", valued_on: AS_OF, share_percent: 100 }.merge(attributes))
    asset.assessment = @report
    asset.user = zakat_user
    travel 1.second
    perform_enqueued_jobs(only: SyncJob) do
      assert asset.save, asset.errors.full_messages.to_sentence
    end
    asset.account
  end

  def line_for(evaluation, account)
    evaluation.asset_lines.find { |line| line.account == account }
  end

  # The reasons that name an asset, as [key, asset name].
  def asset_reviews(evaluation)
    evaluation.reasons.select { |reason| ZakatAssessment::Evaluation::CATEGORY_REVIEWS.include?(reason.key) }.map { |reason| [ reason.key, reason.subject.name ] }
  end

  test "gold kept as savings counts its pure grams at the day's gold price; customary jewelry does not" do
    saved = add("gold", purpose: "saving", metal_grams: 120, metal_purity: "0.875")
    worn = add("gold", purpose: "jewelry", metal_grams: 60, metal_purity: "0.75")
    evaluation = evaluate(@report)

    assert_equal [ "OtherAsset", zakat_user ], [ saved.accountable_type, saved.owner ]
    assert_in_delta (105 * GOLD_PER_GRAM).to_f, line_for(evaluation, saved).contribution_jod.to_f, 0.001
    assert line_for(evaluation, worn).excluded?
    refute line_for(evaluation, worn).needs_review?
    assert_in_delta (9_000 + 105 * GOLD_PER_GRAM).to_f, evaluation.result.base.to_f, 0.001
    # One valuation for the report and its chart: the chart's point for the
    # report date values the gold the same way, not at its saved value.
    assert_in_delta evaluation.result.cash_total.to_f, evaluation.hawl_series.find { |point| point.date == AS_OF }.wealth.to_f, 0.001
  end

  test "jewelry beyond what is customary comes before the headline, named, and adds nothing" do
    much = add("gold", purpose: "jewelry", metal_grams: 900, metal_purity: "0.875", beyond_custom: true)
    evaluation = evaluate(@report)

    assert line_for(evaluation, much).needs_review?
    assert_equal [ [ :jewelry_needs_review, "gold asset" ] ], asset_reviews(evaluation)
    assert_equal :review_needed, evaluation.result.verdict
    assert_equal BigDecimal("9000"), evaluation.result.cash_total
  end

  test "silver at its own 595 g Nisab comes before a Below Nisab headline, named, on both sides of the threshold" do
    @report = zakat_report({ @cash => { share_percent: 1 } }) # 90 JOD of cash, far below the gold-based Nisab
    silver = add("silver", purpose: "saving", metal_grams: 600, metal_purity: "0.999", metal_price_per_gram: "0.6", metal_price_on: AS_OF)
    evaluation = evaluate(@report)

    assert_in_delta 599.4 * 0.6, line_for(evaluation, silver).contribution_jod.to_f, 0.0001
    assert_operator evaluation.result.cash_total, :<, evaluation.result.nisab_amount # the gold-based comparison alone says Below Nisab
    assert_equal :review_needed, evaluation.result.verdict
    assert_equal [ [ :silver_own_nisab, "silver asset" ] ], asset_reviews(evaluation)

    @report.reload.choice_for(silver).update!(metal_grams: 595) # 594.405 g pure: just under
    under = evaluate(@report)
    assert_empty asset_reviews(under)
    assert_equal :below_nisab, under.result.verdict
    assert_includes under.result.conditions, :metal_price_entered

    @report.reload.choice_for(silver).update!(metal_grams: 596, metal_purity: 1) # 596 g pure: over
    assert_equal :review_needed, evaluate(@report).result.verdict
  end

  test "a grazing herd comes before the headline, named, and adds nothing; a herd held for sale counts once, at its value" do
    grazing = add("sheep_goats", purpose: "grazing", head_count: 45, value: 9_000, currency: "JOD")
    for_sale = add("cattle", purpose: "trade", head_count: 4, value: 6_000, currency: "JOD")
    evaluation = evaluate(@report)

    assert line_for(evaluation, grazing).needs_review?
    assert_equal [ [ :livestock_needs_review, "sheep_goats asset" ] ], asset_reviews(evaluation)
    assert_equal :review_needed, evaluation.result.verdict
    assert_equal BigDecimal("6000"), line_for(evaluation, for_sale).contribution_jod
    assert_equal BigDecimal("15000"), evaluation.result.cash_total
  end

  test "gold or silver is left out before it was held, and a price entered for a later date is never used" do
    held_from = AS_OF - 30
    gold = add("gold", purpose: "saving", valued_on: held_from, metal_grams: 100, metal_purity: "1", metal_price_per_gram: "90", metal_price_on: AS_OF)
    silver = add("silver", purpose: "saving", valued_on: held_from, metal_grams: 100, metal_purity: "0.999", metal_price_per_gram: "0.6", metal_price_on: AS_OF)
    evaluation = evaluate(@report)
    assert_equal BigDecimal("9000"), line_for(evaluation, gold).contribution_jod # 100 g at the 90 JOD entered for the report date

    # Ten days earlier the entered price (dated later) is not used: gold takes
    # that day's published price, silver has none and needs a price.
    seed_gold_for_nisab(7_000, on: AS_OF - 10, series: false)
    @report.update!(as_of_date: AS_OF - 10)
    earlier = evaluate(@report)
    assert_in_delta (100 * GOLD_PER_GRAM).to_f, line_for(earlier, gold).contribution_jod.to_f, 0.001
    assert_equal :metal_price_after_date, line_for(earlier, silver).reason
    assert_includes earlier.reasons.map { |reason| [ reason.key, reason.subject ] }, [ :metal_price_after_date, silver ]
    # The chart's series values it the same way on that day, and not before it was held.
    gold_only = ZakatAssessment::Evaluation.instance_method(:metal_value_on).bind(earlier)
    gold_prices = earlier.send(:rates).daily_quotes(ZakatAssessment::Rates::GOLD, from: held_from - 1, to: AS_OF - 10)
    assert_in_delta (100 * GOLD_PER_GRAM).to_f, gold_only.call(@report.choice_for(gold), AS_OF - 10, gold_prices).to_f, 0.001

    @report.update!(as_of_date: held_from - 1)
    seed_gold_for_nisab(7_000, on: held_from - 1, series: false)
    before = evaluate(@report)
    assert_equal [ false, BigDecimal("0") ], [ line_for(before, gold).held, line_for(before, gold).contribution_jod ]
    refute_includes before.reasons.map(&:key), :metal_price_after_date
  end

  test "property used for work (a shop, office or workshop) is not counted; property held for sale is" do
    shop = add("home", purpose: "operating", value: 50_000, currency: "JOD")
    plot = add("land", purpose: "trade", value: 10_000, currency: "JOD")
    evaluation = evaluate(@report)

    assert line_for(evaluation, shop).excluded?
    assert_equal BigDecimal("0"), line_for(evaluation, shop).contribution_jod
    assert_equal BigDecimal("10000"), line_for(evaluation, plot).contribution_jod
    assert_equal BigDecimal("19000"), evaluation.result.cash_total
  end

  test "each kind takes only its own purposes and the facts it needs" do
    build = ->(attributes) do
      ZakatAssessment::NewAsset.new({ name: "Asset", valued_on: AS_OF }.merge(attributes)).tap do |asset|
        asset.assessment = @report
        asset.user = zakat_user
      end
    end

    ring = build.(kind: "gold", purpose: "rental", metal_grams: 5, metal_purity: "0.875")
    refute ring.valid?
    assert_includes ring.errors.attribute_names, :purpose

    silver = build.(kind: "silver", purpose: "saving", metal_grams: 100, metal_purity: "0.925")
    refute silver.valid?
    assert silver.errors.of_kind?(:metal_price_per_gram, :blank)

    camels = build.(kind: "camels", purpose: "grazing", value: 10)
    refute camels.valid?
    assert_includes camels.errors.attribute_names, :head_count

    later = build.(kind: "land", purpose: "saving", value: 1_000, valued_on: AS_OF + 1)
    refute later.valid?
    assert later.errors.of_kind?(:valued_on, :after_report)
  end
end

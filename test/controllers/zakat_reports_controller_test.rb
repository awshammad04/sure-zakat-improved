require "test_helper"
require Rails.root.join("test/support/zakat_test_helper").to_s

# The report's requests: who can read and change what (spec §16), the first
# report, account details, debts, rates, dates and the Hawl, and what the
# pages show.
class ZakatReportsControllerTest < ActionDispatch::IntegrationTest
  include ZakatTestHelper

  setup do
    setup_zakat_clock
    @cash = zakat_account("Cash JOD", opening: 6_000)
    @usd = zakat_account("Savings USD", opening: 4_000, currency: "USD", subtype: "savings")
    seed_quote("USD", on: AS_OF, rate: "0.709")
    seed_series("USD", rate: "0.709")
    seed_gold_for_nisab(7_000)
    sign_in zakat_user
  end

  def report_section
    Nokogiri::HTML(response.body).at_css("[data-testid='zakat-report']")
  end

  def choose_report_date(date)
    patch zakat_report_date_path, params: { zakat_assessment: { as_of_date: date.iso8601 } }
    assert_redirected_to zakat_report_path
  end

  def correct_hawl_date(date)
    get edit_zakat_report_hawl_path
    revision = css_select("input[name='zakat_assessment[hawl_dates_revision]']").first["value"]
    key = css_select("input[name='zakat_assessment[hawl_cycle_key]']").first["value"]
    patch zakat_report_hawl_path, params: { zakat_assessment: { hawl_due_date: date.iso8601, hawl_dates_revision: revision, hawl_cycle_key: key } }
    assert_redirected_to zakat_report_path(anchor: "zakat-hawl")
  end

  def assert_hawl_chart(testid, start, due)
    element = css_select("[data-testid='#{testid}'] [data-controller='zakat-hawl-chart']").first
    assert element, "Expected #{testid}"
    chart = JSON.parse(element["data-zakat-hawl-chart-data-value"])
    assert_equal [ start.iso8601, due.iso8601 ], chart.fetch("hawl").values_at("start", "due")
    chart
  end

  def assert_private_zakat_amounts(selector)
    css_select(selector).each do |section|
      section.xpath(".//text()").select { |node| node.text.match?(/\d[\d,.]*\s+(?:JOD|USD)\b/) }.each do |node|
        assert node.ancestors.any? { |parent| parent["class"].to_s.split.include?("privacy-sensitive") },
               "Unmasked financial text: #{node.text.strip}"
      end
    end
  end

  test "drawer saves deliver their own feedback without leaving flash for a competing refresh" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    get edit_zakat_report_date_path
    assert_select "#notification-tray #zakat-save-feedback[data-turbo-permanent][role=status]", 1
    patch zakat_report_date_path, params: { zakat_assessment: { as_of_date: (AS_OF - 1).iso8601 } },
                                 as: :turbo_stream
    assert_response :success
    saved_response = response.body
    assert_equal AS_OF - 1, assessment.reload.as_of_date
    assert_select "turbo-stream[action=update][target=zakat-save-feedback]", text: /Assessment date changed\./
    assert_select "turbo-stream[action=redirect][target=?]", zakat_report_path

    get zakat_report_path
    assert_response :success
    assert_select "#notification-tray", text: /Assessment date changed\./, count: 0
    assert_includes saved_response, "Assessment date changed."
  end

  test "each assessment state has one primary next step beside the result" do
    with_test_publication(7_000)
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    get zakat_report_path
    assert_select "#zakat-result[data-verdict=zakat_due]"
    assert_select "[data-testid='zakat-report'] [data-testid='zakat-primary-action']", 1
    assert_select "#zakat-result [data-testid='zakat-primary-action'][href=?]", zakat_report_past_years_path(year: AS_OF.iso8601)
    assert_select "#zakat-result [data-testid='zakat-calc-base']", text: /8,836\.000 JOD/
    assert_select "#zakat-details details:not([open]) [data-testid='zakat-inputs']"

    seed_quote("USD", on: AS_OF + 1, rate: "0.75")
    assessment.update!(as_of_date: AS_OF + 1)
    assessment.confirm_coverage!
    confirm_debts(assessment)
    get zakat_report_path
    assert_select "#zakat-result[data-verdict=estimated]"
    assert_select "[data-testid='zakat-report'] [data-testid='zakat-primary-action']", 1
    assert_select "#zakat-result [data-testid='zakat-primary-action']", text: "View that date"
    assert_select "#zakat-result [data-testid='zakat-calc-zakat']", text: /225\.000 JOD/
    assert_select "#zakat-details [data-testid='zakat-estimate-explanation']", text: /completed on/

    assessment = zakat_report({ @cash => { share_percent: 1 }, @usd => { share_percent: 0 } })
    get zakat_report_path
    assert_select "#zakat-result[data-verdict=below_nisab]"
    assert_select "[data-testid='zakat-report'] [data-testid='zakat-primary-action']", 1
    assert_select "#zakat-result [data-testid='zakat-primary-action'][href='#zakat-accounts']"
    assert_select "#zakat-result [data-testid='zakat-calc-zakat']", text: /None \(below Nisab\)/

    in_progress = HAWL_START + 100
    seed_quote("USD", on: in_progress, rate: "0.709")
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" }, as_of: in_progress)
    get zakat_report_path
    assert_select "#zakat-result[data-verdict=hawl_in_progress]"
    assert_select "[data-testid='zakat-report'] [data-testid='zakat-primary-action']", 1
    assert_select "#zakat-result [data-testid='zakat-primary-action'][data-turbo-frame=drawer]", text: "Review Hawl dates"

    zakat_report({ @cash => "all_mine", @usd => { share_percent: nil } })
    get zakat_report_path
    assert_select "#zakat-result[data-verdict=review_needed]"
    assert_select "[data-testid='zakat-report'] [data-testid='zakat-primary-action']", 1
    assert_select "#zakat-result [data-testid='zakat-primary-action'][href=?]", edit_zakat_report_account_path(@usd)
    assert_select "[data-testid='zakat-calc-missing']", 0
    assert_select "#zakat-result [data-testid='zakat-calc-base']", text: /Not worked out yet/

    add_entry(@cash, date: AS_OF - 1, amount: 10)
    @cash.sync_later
    get zakat_report_path
    assert_select "#zakat-result[data-verdict=updating]"
    assert_select "[data-testid='zakat-report'] [data-testid='zakat-primary-action']", 1
    assert_select "#zakat-result", text: /Balances are being updated.*No unverified amount is shown/m
    assert_select "[data-testid='zakat-amount']", 0
  end

  test "an empty report keeps first use simple and offers only its own saved history" do
    @cash.destroy!
    @usd.destroy!
    assessment = zakat_report({})
    other = ZakatAssessment.create!(user: users(:family_admin), as_of_date: AS_OF)
    other.payments.create!(hawl_end_on: AS_OF, amount: 75, paid_on: TODAY)

    get zakat_report_path
    assert_select "[data-testid='zakat-empty']", 1
    assert_select "[data-testid='zakat-past-years-link']", 0
    assert_select "[data-testid='zakat-empty'] a[href=?]", new_account_path(step: "method_select", classification: "asset", return_to: zakat_report_path)

    assessment.update!(known_hawl_year_dates: { AS_OF.iso8601 => HAWL_START.iso8601 })
    get zakat_report_path
    assert_select "[data-testid='zakat-empty'] a[href=?]", zakat_report_past_years_path, text: "Review past years"

    assessment.update!(known_hawl_year_dates: {})
    payment = assessment.payments.create!(hawl_end_on: AS_OF, amount: 50, paid_on: TODAY)
    get zakat_report_path
    assert_select "[data-testid='zakat-past-years-link']", 1
    get zakat_report_past_years_path
    assert_select "[data-testid='zakat-unmatched-payments']", text: /50\.000 JOD/

    payment.destroy!
    assessment.past_year_estimates.create!(hawl_end_on: AS_OF, wealth: 8_000, nisab: 7_000, basis: "Savings book")
    get zakat_report_path
    assert_select "[data-testid='zakat-past-years-link']", 1
    get zakat_report_past_years_path
    assert_select "[data-testid='zakat-past-year-due']", text: /200\.000 JOD/
  end

  test "report and Past Years protect financial text while payment and year controls remain interactive" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    assessment.payments.create!(hawl_end_on: AS_OF, amount: 50, paid_on: TODAY, note: "50 JOD paid")
    assessment.past_year_estimates.create!(hawl_end_on: AS_OF, wealth: 8_000, nisab: 7_000, basis: "8,000 JOD on statement")
    get zakat_report_path
    assert_private_zakat_amounts("[data-testid='zakat-report']")

    get zakat_report_past_years_path(year: AS_OF)
    assert_private_zakat_amounts("[data-testid='zakat-past-years']")
    assert_select "[data-testid='zakat-payment-totals'].privacy-sensitive", text: /Paid: 50\.000 JOD.*Remaining: 170\.900 JOD/
    assert_select "[data-testid='zakat-payment-form'] input[name='zakat_payment[amount]'].privacy-sensitive-interactive", 1
    assert_select "a[data-testid='zakat-year-option'].privacy-sensitive", 0
    assert_select "[data-testid='zakat-payment-form'] button.privacy-sensitive", 0

    estimate_end = HAWL_START - 10
    assessment.past_year_estimates.create!(hawl_end_on: estimate_end, wealth: 8_000, basis: "Partial statement")
    assessment.payments.create!(hawl_end_on: estimate_end, amount: 25, paid_on: TODAY)
    get zakat_report_past_years_path(year: estimate_end)
    assert_select "[data-testid='zakat-payment-status'] .privacy-sensitive", text: /Paid so far: 25\.000 JOD/
    assert_private_zakat_amounts("[data-testid='zakat-past-years']")
  end

  test "share and manual debt drawers protect amounts without disabling their inputs" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    get edit_zakat_report_account_path(@usd)
    assert_private_zakat_amounts("[data-testid='zakat-account-form']")
    assert_select "input[name='zakat_account_choice[share_amount]'].privacy-sensitive.privacy-sensitive-interactive:not([disabled])", 1
    assert_select "input[name='zakat_account_choice[interest_amount]'].privacy-sensitive.privacy-sensitive-interactive", 1

    debt = assessment.debt_items.create!(kind: "manual", name: "Rent", amount: 100, currency: "JOD", due_on: AS_OF)
    get edit_zakat_report_debt_path(debt)
    assert_select "input[name='zakat_debt_item[amount]'].privacy-sensitive.privacy-sensitive-interactive:not([disabled])", 1
  end

  test "the Reports page links to the Zakat report" do
    get reports_path
    assert_response :success
    assert_select "a[href=?]", zakat_report_path
  end

  test "the Zakat report can be turned off in Settings and back on, keeping the answers" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    patch user_path(zakat_user), params: { user: { zakat_enabled: "false", redirect_to: "preferences" } }
    refute zakat_user.reload.zakat_enabled?

    get reports_path
    assert_select "[data-testid='zakat-report-link']", count: 0
    get zakat_report_path
    assert_redirected_to reports_path
    assert_equal "The Zakat report is turned off. Turn it on in Settings → Preferences.", flash[:alert]

    patch user_path(zakat_user), params: { user: { zakat_enabled: "true", redirect_to: "preferences" } }
    get zakat_report_path
    assert_response :success
    assert_equal 2, zakat_user.zakat_assessment.account_choices.count
  end

  test "the first visit starts a report with every eligible account included and nothing declared" do
    seed_quote("USD", on: TODAY, rate: "0.709")
    seed_gold_for_nisab(7_000, on: TODAY)

    assert_difference -> { ZakatAssessment.count }, 1 do
      get zakat_report_path
    end
    assert_response :success

    assessment = zakat_user.reload.zakat_assessment
    assert_equal [ @cash.id, @usd.id ].sort, assessment.included_account_ids.sort
    assert assessment.account_choices.all? { |choice| choice.ownership.nil? }
    assert_select "[data-testid='zakat-account-row']", 2
    assert_select "[data-testid='zakat-state']", text: /Review needed/
  end

  test "missing quotes are fetched in the background, never while rendering" do
    on = AS_OF + 1
    ZakatRateQuote.where(base: "XAU", requested_on: (on - ZakatAssessment::Rates::MAX_QUOTE_AGE_DAYS)..on).delete_all
    ZakatAssessment.start_for!(zakat_user).update!(as_of_date: on)

    assert_enqueued_with(job: ZakatRatesJob) do
      get zakat_report_path
    end
    assert_response :success
    assert_select "[data-testid='zakat-state']", text: "Getting rates"
  end

  test "a direct Past Years visit loads missing series, backs off after failure, and recovers" do
    Rails.stubs(:cache).returns(ActiveSupport::Cache::MemoryStore.new)
    with_test_publication(5_000)
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    ZakatAssessment::Rates.unstub(:series_requests)
    usd_request = ZakatAssessment::Rates.series_requests([ "USD" ], from: HAWL_START, to: AS_OF).sole
    ZakatAssessment::Rates.record_series_result(usd_request, 1)

    provider = mock
    unavailable = Provider::Response.new(success?: false, data: nil, error: Provider::Error.new("Timed out"))
    rate = Provider::ExchangeRateConcept::Rate.new(date: HAWL_START, from: "XAU", to: "JOD", rate: gold_per_ounce_for(7_000), observed: true)
    recovered = Provider::Response.new(success?: true, data: [ rate ], error: nil)
    provider.expects(:fetch_exchange_rates).with(from: "XAU", to: "JOD", start_date: HAWL_START, end_date: AS_OF)
      .twice.returns(unavailable, recovered)
    source = ZakatAssessment::RateSource::Source.new(key: PMA, provider: provider)
    book = ZakatAssessment::RateSource.new(sources: [ source ], family: zakat_user.family)
    ZakatAssessment::RateSource.stubs(:default).with(family: zakat_user.family).returns(book)
    Family.any_instance.expects(:broadcast_refresh).twice

    path = zakat_report_past_years_path(year: AS_OF.iso8601)
    assert_enqueued_jobs(1, only: ZakatRatesJob) { get path }
    assert_response :success
    assert_select "[role='status']", text: /Getting historical rates/
    assert_select "[data-testid='zakat-year-option']", count: 0
    assert_no_enqueued_jobs(only: ZakatRatesJob) do
      get zakat_report_path
      get path
    end
    perform_enqueued_jobs(only: ZakatRatesJob)

    assert_no_enqueued_jobs(only: ZakatRatesJob) do
      get path
      assert_select "[role='status']", text: /Historical rates are unavailable/
      assert_select "[role='status']", text: /Getting historical rates/, count: 0
      get zakat_report_path
      assert_select "[data-testid='zakat-hawl-status']", text: /Historical rates are unavailable/
      get path
    end
    assert DebugLogEntry.exists?(family: zakat_user.family, provider_key: PMA, category: "exchange_rates")

    travel 6.minutes
    assert_enqueued_jobs(1, only: ZakatRatesJob) { get path }
    perform_enqueued_jobs(only: ZakatRatesJob)

    assert_no_enqueued_jobs(only: ZakatRatesJob) { get path }
    assert_select "[role='status']", text: /Historical rates are unavailable|Getting historical rates/, count: 0
    assert_select "[data-testid='zakat-year-option'][aria-current='true'][href=?]", path
    assert_select "[data-testid='zakat-year-panel']", 1
  end

  test "Past Years schedules a missing anniversary quote even when report-date quotes are ready" do
    with_test_publication(5_000)
    report_date = AS_OF + 1
    report = zakat_report({ @cash => "all_mine", @usd => { included: false } }, as_of: report_date, debts: false)
    report.debt_items.create!(kind: "manual", name: "Loan", amount: 100, currency: "CHF", due_on: AS_OF, share_percent: 100)
    seed_quote("CHF", on: report_date, rate: "0.9")

    assert_no_enqueued_jobs(only: ZakatRatesJob) { get zakat_report_path }
    assert_enqueued_jobs(1, only: ZakatRatesJob) { get zakat_report_past_years_path(year: AS_OF.iso8601) }
    assert_response :success
    assert_select "[data-testid='zakat-past-year-quotes']", text: /CHF.*Being fetched/
  end

  test "English amounts always carry ISO codes with the currency's own decimals, never symbols" do
    zakat_report({ @cash => "all_mine", @usd => { ownership: "partly_mine", share_percent: 40 } })
    get zakat_report_path
    text = report_section.text

    assert_includes text, "6,000.000 JOD"
    assert_includes text, "4,000.00 USD"
    assert_includes text, "1,600.00 USD"
    assert_includes text, "7,134.400 JOD"
    refute_includes text, "د.ا"
    refute_match(/\$\s?\d/, text)
    refute_includes text, "PS-CASH-V1"
    assert_select "[data-testid='zakat-comparison']", text: /Above Nisab/
    assert_select "[data-testid='zakat-nisab-source']", text: /Gold-based estimate · 4 Dec 2026 · 85 g × 82\.353 JOD per gram/
    assert_select "[data-testid='zakat-as-of']", text: /4 December 2026 \(23 Jumada al-Akhirah 1448 AH\)/
  end

  test "the report explains why each account and asset counts or not, and why the amount is an estimate" do
    land = zakat_asset("Land for sale", value: 2_000)
    car = zakat_asset("Family car", value: 9_000, type: "Vehicle")
    report = zakat_report({ @cash => "all_mine", @usd => { share_percent: 40 } })
    report.account_choices.create!(account: land, included: false, purpose: "trade", share_percent: 50)
    report.account_choices.create!(account: car, included: false, purpose: "personal")
    get zakat_report_path

    assert_select "#zakat-explanation", 0 # no separate "How we got this amount" section
    assert_select "[data-testid='zakat-calc-zakat']", text: /Estimated Zakat at 2\.5%\s+203\.360 JOD/
    assert_select "#zakat-result [data-testid='zakat-conditions']", text: /estimate/

    items = css_select("#zakat-details [data-testid='zakat-inputs'] [data-testid='zakat-explain-item']").map { |item| item.text.squish }
    assert items.any? { |item| item.start_with?("Savings USD USD") && item.include?("You own 40% of this.") && item.include?("1 USD = 0.709 JOD") && item.end_with?("1,134.400 JOD") }, items.inspect
    assert items.any? { |item| item.start_with?("Land for sale JOD") && item.include?("Included because you hold it for resale. You own 50% of this.") && item.end_with?("1,000.000 JOD") }, items.inspect
    assert items.any? { |item| item.start_with?("Family car JOD") && item.include?("Excluded because you use it personally.") && item.end_with?("Not counted") }, items.inspect
  end

  test "an account with something missing says Not known yet, never zero, with its fix, under See inputs and sources" do
    zakat_report({ @cash => "all_mine", @usd => { share_percent: nil } })
    get zakat_report_path

    assert_select "[data-testid='zakat-calc-cash']", text: /Cash\s+Not known yet/
    assert_select "[data-testid='zakat-calc-base']", text: /Eligible wealth\s+Not worked out yet/
    assert_select "[data-testid='zakat-inputs'] [data-testid='zakat-explain-item']", text: /Savings USD/ do
      assert_select "[data-testid='zakat-explain-contribution']", text: "Not known yet"
      assert_select "a[href=?]", edit_zakat_report_account_path(@usd), text: "Set share"
    end
  end

  test "the Nisab card and the day-by-day chart show how far the base is from Nisab over the Hawl year" do
    zakat_report({ @cash => "all_mine", @usd => { share_percent: 40 } })
    get zakat_report_path

    # The status, a "Wealth breakdown" ring of what counted before debts with
    # eligible wealth after debts as a share of Nisab in its centre, every
    # value written out beside it, and the threshold's source and date.
    assert_select "[data-testid='zakat-comparison']", text: /Above Nisab/
    assert_select "[data-testid='zakat-nisab-ring'][aria-label=?]",
                  "Wealth breakdown before debts: Cash 7,134.400 JOD. Eligible wealth after debts is 101% of the Nisab."
    assert_select "[data-testid='zakat-nisab-ring'] figcaption", text: "Wealth breakdown"
    assert_select "[data-testid='zakat-nisab-percent']", text: "101%" # 7,134.4 / 7,000, cut, not rounded up
    assert_select "[data-testid='zakat-nisab-part-cash']", text: /Cash\s+7,134\.400 JOD/
    assert_select "[data-testid='zakat-nisab-figures']", text: /Debts deducted\s+0\.000 JOD\s+Eligible wealth\s+7,134\.400 JOD\s+Nisab threshold\s+7,000\.000 JOD\s+Above Nisab by\s+134\.400 JOD/m
    assert_select "[data-testid='zakat-nisab-formula']", text: /Gold-based estimate · 4 Dec 2026/
    assert_select "[data-testid='zakat-nisab-bars']", 0
    # Review past years sits once, beside the day-by-day chart, not in the Hawl card.
    assert_select "[data-testid='zakat-past-years-link']", 1
    assert_select "#zakat-hawl-chart a[href=?]", zakat_report_past_years_path, text: "Review past years"
    assert_select "#zakat-hawl [data-testid='zakat-past-years-link']", 0
    assert_select "[data-testid='zakat-hawl-progress']", text: /Day 355\s+of 355 days/
    assert_select "#zakat-hawl a[href=?]", edit_zakat_report_hawl_path, text: "Review Hawl dates"

    chart = JSON.parse(css_select("[data-controller='zakat-hawl-chart']").first["data-zakat-hawl-chart-data-value"])
    assert_equal HAWL_START.iso8601, chart["points"].first["d"]
    assert_equal AS_OF.iso8601, chart["points"].last["d"]
    assert_equal (AS_OF - HAWL_START).to_i + 1, chart["points"].size
    assert_equal [ 7134.4, 7000.0 ], chart["points"].last.values_at("w", "n")
    assert_equal({ "start" => HAWL_START.iso8601, "due" => AS_OF.iso8601, "days" => 355 }, chart["hawl"])
    # The Hawl completes on the report date: one marker for both, with its date.
    assert_equal [ [ "start", "Reached Nisab", "14 Dec 2025" ], [ "as_of_due", "Report date · Hawl completes", "4 Dec 2026" ] ],
                 chart["markers"].map { |marker| marker.values_at("kind", "label", "when") }
    assert_equal "Jumada al-Akhirah 1447", chart["hijri_months"].first["name"]
    assert_select "[data-testid='zakat-hawl-chart-table'] tbody tr", minimum: 12
    assert_select "[data-testid='zakat-hawl-chart-table'] tbody tr:first-child td", text: /14 December 2025/
  end

  test "the report stays in English, whatever locale is asked for" do
    zakat_report({ @cash => "all_mine", @usd => { share_percent: 40 } })
    get zakat_report_path(locale: "ar")

    assert_includes report_section.text, "4 December 2026 (23 Jumada al-Akhirah 1448 AH)"
    refute report_section["dir"]
    refute_match(/[؀-ۿ]/, report_section.text)
  end

  test "JOD is shown with a Latin symbol across Sure" do
    assert_equal "JD6,000.000", Money.new(6_000, "JOD").format
  end

  test "account details are reachable only for the user's own eligible accounts" do
    sibling = zakat_user.family.users.create!(email: "sibling@example.com", first_name: "Sib", last_name: "Ling", role: "member",
                                              password: user_password_test, onboarded_at: Time.current)
    member_cash = zakat_account("Member cash", opening: 9_000, owner: sibling)
    shared = zakat_account("Shared cash", opening: 9_000, owner: sibling)
    shared.account_shares.find_or_initialize_by(user: zakat_user).update!(permission: "full_control")
    other_family = accounts(:depository)

    get edit_zakat_report_account_path(@cash)
    assert_response :success

    [ member_cash, shared, other_family ].each do |account|
      get edit_zakat_report_account_path(account)
      assert_response :not_found
      patch zakat_report_account_path(account), params: { zakat_account_choice: { share_basis: "percent", share_percent: "100", interest_status: "none" } }
      assert_response :not_found
    end
    refute ZakatAccountChoice.exists?(account: [ member_cash, shared, other_family ])
  end

  test "the drawer saves a share and the interest answer together, and refuses an incomplete answer in place" do
    ZakatAssessment.start_for!(zakat_user).update!(as_of_date: AS_OF)

    patch zakat_report_account_path(@usd), params: { zakat_account_choice: { share_basis: "percent", share_percent: "140", interest_status: "none" } }
    assert_response :unprocessable_entity
    assert_select "[data-testid='zakat-account-form']"

    patch zakat_report_account_path(@usd), params: { zakat_account_choice: { share_basis: "percent", share_percent: "40" } }
    assert_response :unprocessable_entity

    patch zakat_report_account_path(@usd), params: { zakat_account_choice: { share_basis: "percent", share_percent: "40", interest_status: "none" } }
    assert_redirected_to zakat_report_path(anchor: "zakat-accounts")
    choice = ZakatAccountChoice.find_by!(account: @usd)
    assert_equal BigDecimal("40"), choice.share_percent
    assert_equal "partly_mine", choice.ownership
  end

  test "a share typed as a JOD amount is saved as the percentage it is of the value" do
    ZakatAssessment.start_for!(zakat_user).update!(as_of_date: AS_OF)

    patch zakat_report_account_path(@usd), params: { zakat_account_choice: { share_basis: "amount", share_amount: "1134.4", interest_status: "none" } }
    assert_equal BigDecimal("40"), ZakatAccountChoice.find_by!(account: @usd).share_percent

    patch zakat_report_account_path(@usd), params: { zakat_account_choice: { share_basis: "amount", share_amount: "5000", interest_status: "none" } }
    assert_response :unprocessable_entity
  end

  test "the share calculator works both ways on the server" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    get preview_zakat_report_account_path(@usd, share_basis: "percent", share_percent: "40")
    assert_response :success
    assert_includes response.body, "1,134.400 JOD"
    assert_includes response.body, "(1,600.00 USD)"
    assert_select "[data-testid='zakat-share-preview'][data-amount='1134.4']"

    get preview_zakat_report_account_path(@usd, share_basis: "amount", share_amount: "709")
    assert_includes response.body, "25%"
    assert_select "[data-testid='zakat-share-preview'][data-percent='25']"

    get preview_zakat_report_account_path(@usd, share_basis: "percent", share_percent: "140")
    assert_select "[data-testid='zakat-share-preview'] .text-destructive"
  end

  test "share previews only convert amounts from materialized cash and asset revisions" do
    land = zakat_asset("Land for sale", value: 10_000)
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    add_entry(@usd, date: AS_OF - 1, amount: 1_000)
    land.entries.find_by!(entryable_type: "Valuation").update!(amount: 8_000)

    cash_preview = preview_zakat_report_account_path(@usd, share_basis: "amount", share_amount: "709")
    asset_preview = preview_zakat_report_asset_path(land, share_basis: "amount", share_amount: "2000")
    [ cash_preview, asset_preview ].each do |path|
      get path
      assert_response :success
      assert_select "[data-testid='zakat-share-preview'] .text-destructive"
    end

    run_syncs(@usd, land)
    get cash_preview
    assert_select "[data-testid='zakat-share-preview'][data-percent='33.3333']"
    get asset_preview
    assert_select "[data-testid='zakat-share-preview'][data-percent='25']"
  end

  test "a property's purpose and share are saved from its drawer; other people's properties are not reachable" do
    land = zakat_asset("Land for sale", value: 10_000)
    sibling = zakat_user.family.users.create!(email: "sibling2@example.com", first_name: "Sib", last_name: "Ling", role: "member",
                                              password: user_password_test, onboarded_at: Time.current)
    theirs = zakat_asset("Their land", value: 10_000, owner: sibling)
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    patch zakat_report_asset_path(land), params: { zakat_account_choice: { purpose: "trade", share_basis: "percent", share_percent: "" } }
    assert_response :unprocessable_entity

    patch zakat_report_asset_path(land), params: { zakat_account_choice: { purpose: "trade", share_basis: "percent", share_percent: "50" } }
    assert_redirected_to zakat_report_path(anchor: "zakat-assets")
    choice = ZakatAccountChoice.find_by!(account: land)
    assert_equal [ "trade", BigDecimal("50") ], [ choice.purpose, choice.share_percent ]

    get zakat_report_path
    assert_select "[data-testid='zakat-asset-row']", text: /Land for sale/
    assert_select "[data-testid='zakat-asset-contribution']", text: "5,000.000 JOD"

    get edit_zakat_report_asset_path(theirs)
    assert_response :not_found
    patch zakat_report_asset_path(theirs), params: { zakat_account_choice: { purpose: "personal" } }
    assert_response :not_found
    get edit_zakat_report_asset_path(@cash)
    assert_response :not_found
  end

  test "a completed account leaves the review list" do
    zakat_report({ @cash => "all_mine", @usd => { share_percent: nil } })
    get zakat_report_path
    assert_select "[data-testid='zakat-reason']", text: /Savings USD/

    patch zakat_report_account_path(@usd), params: { zakat_account_choice: { share_basis: "percent", share_percent: "40", interest_status: "none" } }
    get zakat_report_path
    assert_select "[data-testid='zakat-reason']", text: /Savings USD/, count: 0
  end

  test "leaving an account out is remembered, and adding it back keeps its answers" do
    zakat_report({ @cash => "all_mine", @usd => { share_percent: 40 } })

    patch zakat_report_account_path(@usd), params: { zakat_account_choice: { included: "0" } }
    refute ZakatAccountChoice.find_by!(account: @usd).included?

    patch zakat_report_account_path(@usd), params: { zakat_account_choice: { included: "1" } }
    choice = ZakatAccountChoice.find_by!(account: @usd)
    assert choice.included?
    assert_equal BigDecimal("40"), choice.share_percent
  end

  test "coverage and debts are confirmed for the report date only, as they were shown" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" }, coverage: false, debts: false)

    patch zakat_report_path(confirm: "coverage", fingerprint: assessment.coverage_fingerprint)
    patch zakat_report_path(confirm: "debts", fingerprint: evaluate(assessment).debts_fingerprint)

    assessment.reload
    assert_equal AS_OF, assessment.coverage_confirmed_on
    assert_equal AS_OF, assessment.debts_confirmed_on
    assert assessment.debts_confirmed_fingerprint.present?
  end

  test "a confirmation of something that changed after the page was shown confirms nothing" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" }, coverage: false, debts: false)
    shown_coverage = assessment.coverage_fingerprint
    shown_debts = evaluate(assessment).debts_fingerprint
    assessment.debt_items.create!(kind: "manual", name: "Added elsewhere", amount: 50, currency: "JOD", due_on: AS_OF)
    assessment.account_choices.find_by!(account: @usd).update!(included: false)

    patch zakat_report_path(confirm: "coverage", fingerprint: shown_coverage)
    patch zakat_report_path(confirm: "debts", fingerprint: shown_debts)

    assessment.reload
    assert_nil assessment.coverage_confirmed_on
    assert_nil assessment.debts_confirmed_on
  end

  test "leaving out every account keeps the report, with a way to add them back" do
    zakat_report({ @cash => { included: false }, @usd => { included: false } })
    get zakat_report_path

    assert_response :success
    assert_select "[data-testid='zakat-empty']", 0
    assert_select "form[action=?]", zakat_report_account_path(@cash)
    assert_select "[data-testid='zakat-reasons']", text: /No accounts are included/
  end

  test "a corrected completion date is kept with the Hawl year it corrects, and can be dropped again" do
    seed_series("USD", rate: "0.709")
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    payment = assessment.payments.create!(hawl_end_on: AS_OF, amount: 50, paid_on: AS_OF)

    patch zakat_report_hawl_path, params: { zakat_assessment: { hawl_due_date: (AS_OF + 1).iso8601, hawl_due_date_shown: "" } }
    assert_redirected_to zakat_report_path(anchor: "zakat-hawl")
    assert_equal AS_OF + 1, evaluate(assessment).hawl_info.cycle.corrected_due
    # The year now completes the day after the report date: not a past year
    # yet, and its payment moved with it and is still shown.
    assert_equal AS_OF + 1, payment.reload.hawl_end_on
    get zakat_report_past_years_path
    assert_select "[data-testid='zakat-year-option']", 0
    assert_select "[data-testid='zakat-unmatched-payments']", text: /For the year to 5 December 2026.+50\.000 JOD/m

    patch zakat_report_hawl_path, params: { zakat_assessment: { use_calculated_due_date: "1" } }
    assert_nil evaluate(assessment).hawl_info.cycle.corrected_due
    assert_equal AS_OF, payment.reload.hawl_end_on
    get zakat_report_past_years_path
    assert_select "[data-testid='zakat-year-option'][aria-current=true]", text: /Year to 4 December 2026.+Partly paid/m
  end

  test "consecutive corrections stay with their years across report dates and reloads" do
    start = ZakatAssessment::Hijri.new(1446, 6, 23).to_date
    with_test_publication(7_000, from: start)
    cash = zakat_account("Two years of cash", opening: 9_000, opened_on: start)
    assessment = zakat_report({ cash => "all_mine", @cash => { included: false }, @usd => { included: false } }, as_of: HAWL_START)
    first_due = HAWL_START + 1
    second_due = AS_OF + 1
    first_payment = assessment.payments.create!(hawl_end_on: HAWL_START, amount: 50, paid_on: HAWL_START, note: "First year")
    first_estimate = assessment.past_year_estimates.create!(hawl_end_on: HAWL_START, wealth: 9_000, nisab: 7_000, basis: "First year")

    get zakat_report_past_years_path
    assert_hawl_chart("zakat-past-year-chart", start, HAWL_START)
    correct_hawl_date(first_due)
    assert_equal [ first_due, first_due ], [ first_payment.reload.hawl_end_on, first_estimate.reload.hawl_end_on ]

    choose_report_date(AS_OF)
    get zakat_report_path
    assert_hawl_chart("zakat-hawl-chart", first_due, AS_OF)
    assert_select "#zakat-hawl a[href=?]", edit_zakat_report_hawl_path, text: "Review Hawl dates"
    get zakat_report_past_years_path(year: AS_OF.iso8601)
    assert_hawl_chart("zakat-past-year-chart", first_due, AS_OF)
    assessment.reload
    second_payment = assessment.payments.create!(hawl_end_on: AS_OF, amount: 75, paid_on: AS_OF, note: "Second year")
    second_estimate = assessment.past_year_estimates.create!(hawl_end_on: AS_OF, wealth: 9_000, nisab: 7_000, basis: "Second year")

    correct_hawl_date(second_due)
    get zakat_report_path
    assert_hawl_chart("zakat-hawl-chart", first_due, second_due)
    assert_select "[data-testid='zakat-hawl-badge']", text: "In progress"
    get zakat_report_past_years_path
    assert_select "[data-testid='zakat-year-option']", count: 1
    assert_select "[data-testid='zakat-unmatched-payments']", text: /75\.000 JOD/

    choose_report_date(second_due)
    get zakat_report_path
    assert_equal [ "start", "as_of_due" ], assert_hawl_chart("zakat-hawl-chart", first_due, second_due)["markers"].pluck("kind")
    get zakat_report_past_years_path(year: second_due.iso8601)
    assert_select "[data-testid='zakat-year-option']", count: 2
    assert_hawl_chart("zakat-past-year-chart", first_due, second_due)
    assert_select "[data-testid='zakat-year-panel'] li", text: /Second year.*75\.000 JOD/m

    choose_report_date(HAWL_START)
    get zakat_report_path
    assert_hawl_chart("zakat-hawl-chart", start, first_due)
    get zakat_report_past_years_path
    assert_select "[data-testid='zakat-year-option']", count: 0

    choose_report_date(first_due)
    get edit_zakat_report_hawl_path
    assert_select "input[name='zakat_assessment[hawl_due_date]'][value='#{first_due.iso8601}']"
    patch zakat_report_hawl_path, params: { zakat_assessment: { use_calculated_due_date: "1" } }
    assert_redirected_to zakat_report_path(anchor: "zakat-hawl")
    assert_equal [ HAWL_START, HAWL_START ], [ first_payment.reload.hawl_end_on, first_estimate.reload.hawl_end_on ]
    assert_equal [ second_due, second_due ], [ second_payment.reload.hawl_end_on, second_estimate.reload.hawl_end_on ]

    choose_report_date(second_due)
    add_entry(cash, date: AS_OF - 10, amount: 500)
    get zakat_report_past_years_path(year: second_due.iso8601)
    assert_select "[data-testid='zakat-year-panel'] [data-testid='zakat-past-year-wealth']", text: /Not available yet/
    assert_select "[data-testid='zakat-year-panel'] li", text: /Second year.*75\.000 JOD/m
    run_syncs(cash)
    get zakat_report_past_years_path(year: second_due.iso8601)
    assert_hawl_chart("zakat-past-year-chart", HAWL_START, second_due)
    assert_select "[data-testid='zakat-year-panel'] li", text: /Second year.*75\.000 JOD/m
  end

  test "moving a correction refuses an occupied date and payment forms opened before a move" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    payment = assessment.payments.create!(hawl_end_on: AS_OF, amount: 50, paid_on: AS_OF)
    other = assessment.payments.create!(hawl_end_on: AS_OF - 1, amount: 30, paid_on: AS_OF)
    revision = assessment.hawl_dates_revision

    patch zakat_report_hawl_path, params: { zakat_assessment: { hawl_due_date: (AS_OF - 1).iso8601 } }
    assert_response :unprocessable_entity
    assert_equal [ AS_OF, AS_OF - 1 ], [ payment.reload.hawl_end_on, other.reload.hawl_end_on ]
    assert_equal revision, assessment.reload.hawl_dates_revision

    correct_hawl_date(AS_OF + 1)
    assert_no_difference -> { assessment.payments.count } do
      post zakat_report_payments_path, params: { zakat_payment: { hawl_end_on: AS_OF.iso8601, amount: 55, paid_on: AS_OF.iso8601, hawl_dates_revision: revision } }
    end
    assert_match(/Hawl dates changed/, flash[:alert])
    assert_equal [ AS_OF + 1, AS_OF - 1 ], [ payment.reload.hawl_end_on, other.reload.hawl_end_on ]
  end

  test "an existing later-year correction survives an earlier report date and correction" do
    start = ZakatAssessment::Hijri.new(1446, 6, 23).to_date
    with_test_publication(7_000, from: start)
    cash = zakat_account("Two years of cash", opening: 9_000, opened_on: start)
    assessment = zakat_report({ cash => "all_mine", @cash => { included: false }, @usd => { included: false } },
                              hawl_start_date: HAWL_START, hawl_due_date: AS_OF - 1)
    payment = assessment.payments.create!(hawl_end_on: AS_OF - 1, amount: 75, paid_on: AS_OF - 1)

    choose_report_date(HAWL_START - 2)
    correct_hawl_date(HAWL_START - 1)
    choose_report_date(AS_OF - 1)
    get zakat_report_path
    assert_hawl_chart("zakat-hawl-chart", HAWL_START - 1, AS_OF - 1)
    assert_select "[data-testid='zakat-hawl-badge']", text: "Completes today"
    get zakat_report_past_years_path(year: (AS_OF - 1).iso8601)
    assert_hawl_chart("zakat-past-year-chart", HAWL_START - 1, AS_OF - 1)
    assert_select "[data-testid='zakat-year-panel'] li", text: /75\.000 JOD/
    assert_equal AS_OF - 1, payment.reload.hawl_end_on
  end

  test "a failure moving payment associations rolls back the correction and calendar setting" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    payment = assessment.payments.create!(hawl_end_on: AS_OF, amount: 50, paid_on: AS_OF)
    estimate = assessment.past_year_estimates.create!(hawl_end_on: AS_OF, wealth: 9_000, nisab: 7_000, basis: "Savings book")
    get zakat_report_past_years_path
    remembered = assessment.reload.known_hawl_year_dates
    revision = assessment.hawl_dates_revision
    ZakatAssessment.any_instance.expects(:update_columns).raises(ActiveRecord::StatementInvalid, "remembered date update failed")

    assert_raises(ActiveRecord::StatementInvalid) do
      patch zakat_report_hawl_path, params: { zakat_assessment: { hawl_due_date: (AS_OF + 1).iso8601, hijri_offset_days: "1" } }
    end
    assert_equal revision, assessment.reload.hawl_dates_revision
    assert_equal remembered, assessment.known_hawl_year_dates
    assert_equal AS_OF, payment.reload.hawl_end_on
    assert_equal AS_OF, estimate.reload.hawl_end_on
  end

  test "a mistyped year is refused instead of breaking the report" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    patch zakat_report_date_path, params: { zakat_assessment: { as_of_date: "0202-12-04" } }
    assert_response :unprocessable_entity
    get zakat_report_path
    assert_response :success
  end

  test "Past Years uses today's inclusive payment cutoff separately from the report and anniversary dates" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    [ [ AS_OF - 1, 20 ], [ AS_OF, 30 ], [ AS_OF + 1, 40 ], [ TODAY, 50 ] ].each do |paid_on, amount|
      assessment.payments.create!(hawl_end_on: AS_OF, amount: amount, paid_on: paid_on)
    end
    estimate_end = HAWL_START - 10
    assessment.past_year_estimates.create!(hawl_end_on: estimate_end, wealth: 8_000, nisab: 7_000, basis: "Savings book")
    assessment.payments.create!(hawl_end_on: estimate_end, amount: 25, paid_on: TODAY)
    assessment.payments.create!(hawl_end_on: AS_OF + 1, amount: 10, paid_on: TODAY, note: "Unlisted year payment")
    saved = assessment.reload.attributes
    payments = assessment.payments.order(:id).map(&:attributes)

    get zakat_report_past_years_path(year: AS_OF)
    assert_response :success
    assert_select "[data-testid='zakat-payment-cutoff']", text: /through 10 December 2026.*after the saved report date.*anniversary/
    assert_select "[data-testid='zakat-year-panel']", text: /Paid: 140\.000 JOD.*Remaining: 80\.900 JOD/m
    assert_select "[data-testid='zakat-year-option'][aria-current=true]", text: /Paid 140\.000 JOD/
    assert_select "[data-testid='zakat-unmatched-payments']", text: /Unlisted year payment|10\.000 JOD/

    get zakat_report_past_years_path(year: estimate_end)
    assert_select "[data-testid='zakat-year-panel']", text: /Paid: 25\.000 JOD.*Remaining: 175\.000 JOD/m
    assert_equal payments, assessment.payments.order(:id).map(&:attributes)
    assert_equal saved.except("known_hawl_year_dates"), assessment.reload.attributes.except("known_hawl_year_dates")
  end

  test "manual debt removal explains historical recalculation and preserves payments estimates and financial records" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    debt = assessment.debt_items.create!(kind: "manual", name: "Rent owed", amount: 1_000, currency: "JOD", due_on: AS_OF)
    confirm_debts(assessment)
    estimate = assessment.past_year_estimates.create!(hawl_end_on: AS_OF, wealth: 8_000, nisab: 7_000, basis: "Original statement")
    payment = assessment.payments.create!(hawl_end_on: AS_OF, amount: 50, paid_on: TODAY)
    saved = [ estimate.attributes, payment.attributes, @cash.entries.order(:id).map(&:attributes), @cash.balances.order(:id).map(&:attributes) ]
    get zakat_report_past_years_path(year: AS_OF)
    assert_select "[data-testid='zakat-past-year-due']", text: /195\.900 JOD/
    remembered = assessment.reload.known_hawl_year_dates

    get edit_zakat_report_debt_path(debt)
    assert_response :success
    assert_select "[data-testid='zakat-debt-removal-hint']", text: /every affected assessment, including past Hawl years.*does not record repayment.*payments and manual estimates are kept/
    confirm = JSON.parse(css_select("[data-turbo-confirm]").sole["data-turbo-confirm"])
    assert_includes confirm.fetch("body"), "including past Hawl years"
    delete zakat_report_debt_path(debt)
    assert_redirected_to zakat_report_path(anchor: "zakat-debts")

    get zakat_report_past_years_path(year: AS_OF)
    assert_select "[data-testid='zakat-past-year-due']", text: /220\.900 JOD/
    assert_select "[data-testid='zakat-year-panel']", text: /Remaining: 170\.900 JOD/
    assert_equal remembered, assessment.reload.known_hawl_year_dates
    refute assessment.debts_confirmed?(assessment.evaluation(today: TODAY).debts_fingerprint)
    assert_equal saved, [ estimate.reload.attributes, payment.reload.attributes, @cash.entries.order(:id).map(&:attributes), @cash.balances.order(:id).map(&:attributes) ]
  end

  test "historical charts show pre-debt wealth when a bill was paid after the anniversary" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    card = zakat_card("Visa")
    add_entry(card, date: Date.new(2026, 11, 2), amount: 100)
    add_entry(card, date: AS_OF + 1, amount: -100, name: "Later card payment")
    run_syncs(card)
    assessment.update!(as_of_date: TODAY)

    get zakat_report_past_years_path(year: AS_OF)
    assert_select "[data-testid='zakat-past-year-debts_total']", text: /100\.000 JOD/
    assert_select "[data-testid='zakat-past-year-base']", text: /8,736\.000 JOD/
    chart = assert_hawl_chart("zakat-past-year-chart", HAWL_START, AS_OF)
    assert_equal 8_836.0, chart.fetch("points").last.fetch("w")
    assert_select "[data-testid='zakat-past-year-chart']", text: /Wealth before debts.*separately deduct debts due and unpaid on their own date/m
    assert_select "[data-testid='zakat-past-year-chart'] tbody tr:last-child", text: /8,836\.000 JOD/

    get zakat_report_path
    chart = assert_hawl_chart("zakat-hawl-chart", HAWL_START, AS_OF)
    assert_equal 8_836.0, chart.fetch("points").find { |point| point.fetch("d") == AS_OF.iso8601 }.fetch("w")
  end

  test "foreign-currency manual debt and missing debt evidence never become chart deductions" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    debt = assessment.debt_items.create!(kind: "manual", name: "USD debt", amount: 100, currency: "USD", due_on: AS_OF)
    assessment.set_rate_override("USD", rate: BigDecimal("0.8"), on: TODAY, source_title: "Later statement")
    assessment.update!(as_of_date: TODAY)

    get zakat_report_past_years_path(year: AS_OF)
    assert_select "[data-testid='zakat-past-year-debts_total']", text: /70\.900 JOD/
    chart = assert_hawl_chart("zakat-past-year-chart", HAWL_START, AS_OF)
    assert_equal 8_836.0, chart.fetch("points").last.fetch("w")
    assert_select "[data-testid='zakat-past-year-base']", text: /8,765\.100 JOD/

    debt.update!(amount: 20_000)
    get zakat_report_past_years_path(year: AS_OF)
    assert_select "[data-testid='zakat-past-year-base']", text: /0\.000 JOD/
    assert_select "[data-testid='zakat-past-year-due']", text: /0\.000 JOD/
    chart = assert_hawl_chart("zakat-past-year-chart", HAWL_START, AS_OF)
    assert_equal 8_836.0, chart.fetch("points").last.fetch("w")

    debt.update!(amount: 100)
    loan = zakat_loan("Unreviewed installment", balance: 100)
    run_syncs(loan)
    get zakat_report_past_years_path(year: AS_OF)
    assert_select "[data-testid='zakat-past-year-due']", text: /Not worked out/
    assert_select "[data-testid='zakat-past-year-debts_total']", text: /Not available yet/
    assert_select "[data-testid='zakat-past-year-base']", text: /Not available yet/
    chart = assert_hawl_chart("zakat-past-year-chart", HAWL_START, AS_OF)
    assert_equal 8_836.0, chart.fetch("points").last.fetch("w")
  end

  test "debts the user adds are their own; another user's debt ids are not reachable" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    post zakat_report_debts_path, params: { zakat_debt_item: { name: "Rent owed", amount: "100", currency: "jod", due_on: AS_OF.iso8601, share_percent: "100" } }
    debt = zakat_user.zakat_assessment.debt_items.sole
    assert_equal [ "Rent owed", BigDecimal("100"), "JOD" ], [ debt.name, debt.amount, debt.currency ]

    other = ZakatAssessment.create!(user: users(:family_admin), as_of_date: AS_OF)
    other_debt = other.debt_items.create!(kind: "manual", name: "Theirs", amount: 1, currency: "JOD", due_on: AS_OF)
    get edit_zakat_report_debt_path(other_debt)
    assert_response :not_found
    delete zakat_report_debt_path(other_debt)
    assert_response :not_found
    assert ZakatDebtItem.exists?(other_debt.id)
  end

  test "a debt decision is only possible for a line the report shows for the user's own liability" do
    card = zakat_card("Visa")
    add_entry(card, date: Date.new(2026, 10, 20), amount: 100)
    member_card = zakat_card("Member card", owner: users(:family_member))
    run_syncs(card, member_card)
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    patch zakat_report_debt_decision_path(account_id: card.id, due_on: "2026-11-25"), params: { decision: "exclude" }
    assert_redirected_to zakat_report_path(anchor: "zakat-debts")
    refute ZakatDebtItem.find_by!(account: card).included?

    get edit_zakat_report_debt_decision_path(account_id: member_card.id, due_on: "2026-11-25")
    assert_response :not_found
    get edit_zakat_report_debt_decision_path(account_id: card.id, due_on: "2026-11-20")
    assert_response :not_found
  end

  test "a rate can be entered only for a currency the report uses" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    get edit_zakat_report_rate_path("USD")
    assert_response :success
    get edit_zakat_report_rate_path("EUR")
    assert_response :not_found

    patch zakat_report_rate_path("USD"), params: { rate: { rate: "0.71", on: AS_OF.iso8601, source_title: "" } }
    assert_response :unprocessable_entity
    patch zakat_report_rate_path("USD"), params: { rate: { rate: "0.71", on: AS_OF.iso8601, source_title: "Bank board" } }
    assert_equal "0.71", zakat_user.zakat_assessment.reload.rate_overrides.dig("USD", "rate")
  end

  test "the Nisab card marks only a category with an unanswered asset as not known, and leaves out one with nothing in it" do
    zakat_asset("Land plot", value: 2_000) # its purpose isn't answered yet
    zakat_report({ @cash => "all_mine", @usd => { share_percent: 40 } })
    get zakat_report_path

    assert_select "[data-testid='zakat-nisab-part-cash']", text: /Cash\s+7,134\.400 JOD/
    assert_select "[data-testid='zakat-nisab-part-held']", text: /Assets held for sale\s+Not known yet/
    assert_select "[data-testid='zakat-nisab-part-metals']", 0 # no gold or silver at all
  end

  test "the result keeps its dated calculation nearby and the full explanation in the disclosure" do
    seed_quote("USD", on: AS_OF + 3, rate: "0.709")
    seed_gold_for_nisab(7_000, on: AS_OF + 3, series: false)
    zakat_report({ @cash => "all_mine", @usd => { share_percent: 40 } }, as_of: AS_OF + 3)
    get zakat_report_path

    assert_select "#zakat-details h2", text: "Inputs and methodology"
    assert_select "#zakat-result [data-testid='zakat-calculation'] tbody tr", 4
    assert_select "[data-testid='zakat-calc-cash']", text: /Cash\s+7,134\.400 JOD/
    assert_select "[data-testid='zakat-calc-debts']", text: /Eligible debts deducted\s+0\.000 JOD/
    assert_select "[data-testid='zakat-calc-base']", text: /Eligible wealth\s+7,134\.400 JOD/
    assert_select "[data-testid='zakat-calc-zakat']", text: /Estimated Zakat at 2\.5%\s+178\.360 JOD/
    assert_select "[data-testid='zakat-calc-dates']", text: /Report date · 7 December 2026/
    assert_select "[data-testid='zakat-calc-hawl-date']", text: /Hawl completed · 4 December 2026/
    assert_select "[data-testid='zakat-calc-dates']", text: /These figures are for the report date, 7 Dec 2026; .+ on 4 Dec 2026, when the Hawl completed, can differ/
    assert_select "#zakat-details details [data-testid='zakat-inputs']", text: /Each account, asset and debt.+Exchange rates and gold price.+Method/m
    assert_select "[data-testid='zakat-calc-missing']", 0
  end

  test "a report dated after the Hawl completed marks the completion and the report date apart, each with its date" do
    seed_quote("USD", on: AS_OF + 3, rate: "0.709")
    seed_gold_for_nisab(7_000, on: AS_OF + 3, series: false)
    zakat_report({ @cash => "all_mine", @usd => { share_percent: 40 } }, as_of: AS_OF + 3)
    get zakat_report_path

    chart = JSON.parse(css_select("[data-controller='zakat-hawl-chart']").first["data-zakat-hawl-chart-data-value"])
    assert_equal [ [ "start", "Reached Nisab", "14 Dec 2025" ], [ "as_of", "Report date", "7 Dec 2026" ], [ "due", "Hawl completes", "4 Dec 2026" ] ],
                 chart["markers"].map { |marker| marker.values_at("kind", "label", "when") }
  end

  test "completion-date links open the corrected historical year and preserve the saved report and confirmations" do
    report_on = AS_OF + 3
    completion = AS_OF + 1
    seed_quote("USD", on: report_on, rate: "0.75")
    seed_gold_for_nisab(7_000, on: report_on, series: false)
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" }, as_of: report_on)
    correct_hawl_date(completion)

    fields = %w[as_of_date coverage_confirmed_on coverage_confirmed_account_ids debts_confirmed_on debts_confirmed_fingerprint]
    saved_report = assessment.reload.attributes.slice(*fields)
    assert_equal [ report_on, report_on ], saved_report.values_at("coverage_confirmed_on", "debts_confirmed_on")
    historical_path = zakat_report_past_years_path(year: completion.iso8601)

    get zakat_report_path
    assert_select "#zakat-result a[href=?]:not([data-turbo-method])", historical_path, text: "View that date"
    assert_select "#zakat-result [data-testid='zakat-primary-action'][href=?]", historical_path, text: "View that date"
    assert_select "#zakat-details [data-testid='zakat-calculation']", 0
    assert_select "form[action=?]", zakat_report_date_path, count: 0
    assert_select "[data-testid='zakat-amount']", text: /225\.000 JOD/

    get historical_path
    assert_select "[data-testid='zakat-year-option'][aria-current=true][href=?]", historical_path
    assert_select "[data-testid='zakat-year-panel'] h3", text: "Hawl year ending 5 December 2026"
    assert_select "[data-testid='zakat-past-year-due']", text: /220\.900 JOD/
    assert_select "a[href=?]", zakat_report_path, text: "Back to Zakat"
    assert_equal saved_report, assessment.reload.attributes.slice(*fields)

    get zakat_report_path
    assert_select "[data-testid='zakat-as-of']", text: /7 December 2026/
    assert_select "[data-testid='zakat-amount']", text: /225\.000 JOD/
    assert_equal saved_report, assessment.reload.attributes.slice(*fields)
  end

  test "the user cannot set their own Nisab: no threshold page, and the card offers no way to change it" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    get zakat_report_path

    assert_select "[data-testid='zakat-nisab']", text: /Gold-based estimate/
    assert_select "a[href*='/reports/zakat/threshold']", count: 0
    refute_respond_to self, :edit_zakat_report_threshold_path

    get "/reports/zakat/threshold/edit"
    assert_response :not_found
  end

  test "sections offer their actions as buttons: Sure's own Add account flow back to the report, and Add asset" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" }, coverage: false, debts: false)
    get zakat_report_path

    assert_select "#zakat-accounts a[href=?][data-turbo-frame=modal]", new_account_path(step: "method_select", classification: "asset", return_to: zakat_report_path), text: "Add cash held elsewhere"
    assert_select "#zakat-assets a[href=?][data-turbo-frame=drawer]", new_zakat_report_asset_path, text: "Add asset"
    assert_select "#zakat-debts a[href=?]", new_zakat_report_debt_path, text: "Add other debt due"
    # Accept and confirm actions are green.
    assert_select "[data-testid='zakat-coverage'] button.bg-success", text: "Yes, it's all here"
    assert_select "[data-testid='zakat-debts-confirmation'] button.bg-success", text: "Yes, that's all"
    assert_select "header a[href=?]", edit_zakat_report_date_path, text: "Change date"
    # None of them is an underlined text link any more.
    [ new_account_path(step: "method_select", classification: "asset", return_to: zakat_report_path), new_zakat_report_debt_path, edit_zakat_report_date_path ].each do |href|
      assert_select "a.underline[href=?]", href, count: 0
    end
  end

  test "Add asset lists every kind, shows only that kind's fields, and adds the asset to Sure and the report" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    get new_zakat_report_asset_path
    assert_select "[data-testid='zakat-asset-kinds'] a", 10
    get new_zakat_report_asset_path(kind: "gold")
    assert_select "input[name='zakat_assessment_new_asset[metal_grams]']"
    assert_select "input[name='zakat_assessment_new_asset[head_count]']", count: 0
    assert_select "input[type=radio][name='zakat_assessment_new_asset[purpose]']", 3
    get new_zakat_report_asset_path(kind: "land")
    assert_select "label", text: /Your estimated price/
    assert_select "[data-testid='zakat-asset-value-hint']", text: /Sure never estimates the price for you/
    get new_zakat_report_asset_path(kind: "home")
    assert_select "input[type=radio][name='zakat_assessment_new_asset[purpose]'][value=operating]"
    assert_select "label", text: /Used for work.+A shop, office, workshop or other property you use to run your business/m
    get new_zakat_report_asset_path(kind: "camels")
    assert_select "input[name='zakat_assessment_new_asset[head_count]']"
    assert_select "input[name='zakat_assessment_new_asset[metal_grams]']", count: 0

    assert_difference -> { zakat_user.family.accounts.where(owner: zakat_user).count }, 1 do
      post zakat_report_assets_path, params: { zakat_assessment_new_asset: {
        kind: "gold", name: "Bracelets", valued_on: AS_OF.iso8601, purpose: "saving", share_percent: 100, metal_grams: 40, metal_purity: "0.875"
      } }
    end
    assert_redirected_to zakat_report_path(anchor: "zakat-assets")
    account = zakat_user.family.accounts.find_by!(name: "Bracelets")
    choice = zakat_user.zakat_assessment.choice_for(account)
    assert_equal [ "OtherAsset", "gold", "saving", BigDecimal("35") ], [ account.accountable_type, choice.asset_kind, choice.purpose, choice.pure_grams ]

    post zakat_report_assets_path, params: { zakat_assessment_new_asset: { kind: "silver", name: "Set", valued_on: AS_OF.iso8601, purpose: "saving", metal_grams: 100, metal_purity: "0.925" } }
    assert_response :unprocessable_entity
  end

  test "a grazing herd comes before the headline: Review needed names the herd and opens its details" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    travel 1.second
    perform_enqueued_jobs(only: SyncJob) do
      post zakat_report_assets_path, params: { zakat_assessment_new_asset: {
        kind: "sheep_goats", name: "Hill flock", valued_on: AS_OF.iso8601, purpose: "grazing", share_percent: 100, head_count: 45, value: 9_000, currency: "JOD"
      } }
    end
    flock = zakat_user.family.accounts.find_by!(name: "Hill flock")

    get zakat_report_path
    assert_select "[data-testid='zakat-result'][data-verdict='review_needed']"
    assert_select "[data-testid='zakat-reason']", text: /Hill flock is a grazing herd/ do
      assert_select "a[href=?][data-turbo-frame=drawer]", edit_zakat_report_asset_path(flock), text: "Review asset"
    end
    assert_select "#zakat-asset-#{flock.id} [data-testid='zakat-asset-contribution']", text: "Needs review"
  end

  test "past years list each completed year with its payments kept apart, and earlier years take a labelled estimate" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    get zakat_report_path
    assert_select "a[href=?]", zakat_report_past_years_path, text: "Review past years"

    get zakat_report_past_years_path
    assert_response :success
    assert_select "[data-testid='zakat-past-year']", 1
    assert_select "[data-testid='zakat-past-year-due']", text: /220\.900 JOD/ # (6,000 + 2,836) x 2.5%
    assert_select "[data-testid='zakat-past-year'] [data-testid='zakat-calculation-status']", text: /Estimated/ # gold-based Nisab
    assert_select "[data-testid='zakat-past-year'] [data-testid='zakat-payment-status']", text: /Unpaid/
    # One list of years, the newest chosen; one year shown at a time.
    assert_select "[data-testid='zakat-year-switcher'] a[data-testid='zakat-year-option']", 1 do |options|
      assert_equal zakat_report_past_years_path(year: AS_OF.iso8601), options.first["href"]
      assert_equal "true", options.first["aria-current"]
      assert_match(/Due 220\.900 JOD.*Paid 0\.000 JOD/m, options.first.text)
    end
    assert_select "turbo-frame#zakat-past-years-browser[data-turbo-action=advance] [data-testid='zakat-year-panel'] [data-testid='zakat-past-year']", 1
    chart = JSON.parse(css_select("[data-testid='zakat-past-year-chart'] [data-controller='zakat-hawl-chart']").first["data-zakat-hawl-chart-data-value"])
    assert_equal [ AS_OF.iso8601, AS_OF.iso8601 ], [ chart["to"], chart["points"].last["d"] ]
    assert_equal [ [ "start", "Hawl began", "14 Dec 2025" ], [ "due", "Year completed", "4 Dec 2026" ] ], chart["markers"].map { |marker| marker.values_at("kind", "label", "when") }

    post zakat_report_payments_path, params: { zakat_payment: { hawl_end_on: AS_OF.iso8601, amount: 50, paid_on: TODAY.iso8601 } }
    assert_redirected_to zakat_report_past_years_path(year: AS_OF.iso8601, anchor: "zakat-past-years-browser")
    follow_redirect!
    assert_select "[data-testid='zakat-past-year'] [data-testid='zakat-payment-status']", text: /Partly paid/
    assert_select "[data-testid='zakat-past-year'] [data-testid='zakat-payment-progress'] [role=progressbar][aria-valuenow='22']" # 50 of 220.900

    post zakat_report_past_year_estimates_path, params: { zakat_past_year: { hawl_end_on: (HAWL_START - 10).iso8601, wealth: 8_000, basis: "Savings book" } }
    assert_redirected_to zakat_report_past_years_path(year: (HAWL_START - 10).iso8601, anchor: "zakat-past-years-browser")
    follow_redirect!
    # The new estimate is the year shown; the record year waits in the list.
    assert_select "[data-testid='zakat-year-option']", 2
    assert_select "[data-testid='zakat-year-option'][aria-current=true]", text: /Year to 4 December 2025.*Your estimate.*Needs review.*Not worked out/m
    assert_select "[data-testid='zakat-past-year']", 0
    assert_select "[data-testid='zakat-estimated-year']", text: /Estimate/
    assert_select "[data-testid='zakat-estimated-year'] [data-testid='zakat-calculation-status']", text: /Needs review/ # no Nisab given
    assert_select "[data-testid='zakat-estimated-year'] [data-testid='zakat-payment-status']", count: 0

    get zakat_report_past_years_path(year: AS_OF.iso8601)
    assert_select "[data-testid='zakat-past-year'] [data-testid='zakat-payment-status']", text: /Partly paid/
    assert_select "[data-testid='zakat-estimated-year']", 0

    other = ZakatAssessment.create!(user: users(:family_admin), as_of_date: AS_OF)
    payment = other.payments.create!(hawl_end_on: AS_OF, amount: 10, paid_on: AS_OF)
    delete zakat_report_payment_path(payment)
    assert_response :not_found
    assert ZakatPayment.exists?(payment.id)
  end

  test "a past year missing its Nisab shows Needs review and offers an estimate, never Nothing due" do
    ZakatRateQuote.where(base: "XAU").where("requested_on > ?", HAWL_START + 3).delete_all # no gold price after the Hawl began
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    get zakat_report_past_years_path

    assert_select "[data-testid='zakat-past-year'][data-status=needs_review]", 1
    assert_select "[data-testid='zakat-past-year'] [data-testid='zakat-calculation-status']", text: /Needs review/
    assert_select "[data-testid='zakat-past-year'] [data-testid='zakat-payment-status']", count: 0
    assert_select "[data-testid='zakat-past-year-due']", text: /Not worked out/
    assert_select "[data-testid='zakat-estimate-this-year']"
    assert_no_match /Nothing due/, response.body
  end

  test "the report and its past year show the same entered rate and source" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    url = "https://example.com/statement"
    assessment.set_rate_override("USD", rate: BigDecimal("0.8"), on: AS_OF, source_title: "Bank statement", source_url: url)
    assessment.save!
    rate_details = /1 USD = 0\.8 JOD.*Entered by you, 4 December 2026.*Bank statement/m

    get zakat_report_path
    assert_select "[data-testid='zakat-amount']", text: /230\.000 JOD/
    assert_select "[data-testid='zakat-rates'] li", text: rate_details do
      assert_select "a[href=?]", url, text: "Bank statement"
    end

    get zakat_report_past_years_path(year: AS_OF)
    assert_select "[data-testid='zakat-past-year-due']", text: /230\.000 JOD/
    assert_select "[data-testid='zakat-past-year-quotes'] li", text: rate_details do
      assert_select "a[href=?]", url, text: "Bank statement"
    end
  end

  test "a completed year keeps its payment while a backdated balance is unverified and recalculates after sync" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    get zakat_report_past_years_path(year: AS_OF)
    assert_select "[data-testid='zakat-past-year-due']", text: /220\.900 JOD/
    payment = assessment.payments.create!(hawl_end_on: AS_OF, amount: 50, paid_on: TODAY, note: "Saved contribution")

    add_entry(@cash, date: AS_OF - 4, amount: 1_000)
    get zakat_report_past_years_path(year: AS_OF)
    assert_select "[data-testid='zakat-year-option'][aria-current=true]", text: /Year to 4 December 2026.*Needs review/m
    assert_select "[data-testid='zakat-past-year-wealth']", text: /Not available yet/
    assert_select "[data-testid='zakat-past-year-due']", text: /Not worked out/
    assert_select "[data-testid='zakat-payment-status']", text: /Paid so far: 50\.000 JOD/
    assert_select "[data-testid='zakat-past-year'] li", text: /Saved contribution.*50\.000 JOD/m
    assert_select "[data-testid='zakat-unmatched-payments']", count: 0

    run_syncs(@cash)
    get zakat_report_past_years_path(year: AS_OF)
    assert_select "[data-testid='zakat-past-year-due']", text: /195\.900 JOD/
    assert_select "[data-testid='zakat-payment-status']", text: /Partly paid/
    assert_select "[data-testid='zakat-past-year'] li", text: /Saved contribution.*50\.000 JOD/m
    assert_equal AS_OF, payment.reload.hawl_end_on
  end

  test "a saved estimate gives way to the synchronized calculation while its basis and payments stay with the year" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    get zakat_report_past_years_path(year: AS_OF)
    add_entry(@cash, date: AS_OF - 4, amount: 1_000)

    post zakat_report_past_year_estimates_path, params: {
      zakat_past_year: { hawl_end_on: AS_OF.iso8601, wealth: 1_600, nisab: 1_000, basis: "Balance from my savings book" }
    }
    assert_redirected_to zakat_report_past_years_path(year: AS_OF.iso8601, anchor: "zakat-past-years-browser")
    estimate = assessment.past_year_estimates.find_by!(hawl_end_on: AS_OF)
    payment = assessment.payments.create!(hawl_end_on: AS_OF, amount: 50, paid_on: TODAY, note: "Saved contribution")
    estimate_attributes = estimate.attributes
    payment_attributes = payment.attributes

    get zakat_report_past_years_path(year: AS_OF)
    assert_select "[data-testid='zakat-year-option'][aria-current=true]", text: /Estimated.*Paid.*Due 40\.000 JOD.*Paid 50\.000 JOD/m
    assert_select "[data-testid='zakat-past-year-wealth']", text: /Not available yet/
    assert_select "[data-testid='zakat-estimate-figures']", text: /Your estimate for this year.*40\.000 JOD/m
    assert_select "[data-testid='zakat-past-year-due']", text: /40\.000 JOD/
    assert_select "[data-testid='zakat-payment-status']", text: "Paid"
    assert_select "[data-testid='zakat-payment-progress'] [role=progressbar][aria-valuenow='100']"
    assert_select "[data-testid='zakat-year-panel']", text: /Remaining:/, count: 0

    run_syncs(@cash)
    get zakat_report_past_years_path(year: AS_OF)
    assert_select "[data-testid='zakat-year-option'][aria-current=true]", text: /Estimated.*Partly paid.*Due 195\.900 JOD.*Paid 50\.000 JOD/m
    assert_select "[data-testid='zakat-year-option'][aria-current=true]", text: /Your estimate/, count: 0
    assert_select "[data-testid='zakat-past-year-due']", text: /195\.900 JOD/
    assert_select "[data-testid='zakat-payment-status']", text: "Partly paid"
    assert_select "[data-testid='zakat-payment-progress'] [role=progressbar][aria-valuenow='25']"
    assert_select "[data-testid='zakat-year-panel']", text: /Remaining: 145\.900 JOD/
    assert_select "[data-testid='zakat-year-panel'] li", text: /Saved contribution.*50\.000 JOD/m
    assert_select "[data-testid='zakat-unmatched-payments']", count: 0
    assert_select "[data-testid='zakat-estimate-figures']", text: /Saved for reference.*Balance from my savings book.*Zakat from this saved estimate\s+40\.000 JOD/m

    assert_equal estimate_attributes, estimate.reload.attributes
    assert_equal payment_attributes, payment.reload.attributes
  end

  test "a recorded year below Nisab takes priority over a saved estimate with an amount due" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    assessment.past_year_estimates.create!(hawl_end_on: AS_OF, wealth: 8_000, nisab: 7_000, basis: "Old balance statement")
    assessment.payments.create!(hawl_end_on: AS_OF, amount: 50, paid_on: TODAY)
    add_entry(@cash, date: AS_OF - 4, amount: 3_000)
    run_syncs(@cash)

    get zakat_report_past_years_path(year: AS_OF)
    assert_select "[data-testid='zakat-year-option'][aria-current=true]", text: /Below Nisab.*No Zakat due/m
    assert_select "[data-testid='zakat-past-year-due']", text: /0\.000 JOD/
    assert_select "[data-testid='zakat-payment-status']", text: "Paid so far: 50.000 JOD"
    assert_select "[data-testid='zakat-payment-progress']", count: 0
    assert_select "[data-testid='zakat-year-panel']", text: /Remaining:/, count: 0
    assert_select "[data-testid='zakat-estimate-figures']", text: /Saved for reference.*Old balance statement/m
  end

  test "a previously listed unpaid year stays selectable while interest is unresolved" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    get zakat_report_past_years_path(year: AS_OF)
    assert_select "[data-testid='zakat-past-year-due']", text: /220\.900 JOD/

    choice = assessment.choice_for(@cash)
    choice.update!(interest_status: "unknown")
    get zakat_report_past_years_path(year: AS_OF)
    assert_select "[data-testid='zakat-year-option'][aria-current=true]", text: /Year to 4 December 2026.*Needs review/m
    assert_select "[data-testid='zakat-past-year-wealth']", text: /Not available yet/
    assert_select "[data-testid='zakat-past-year-due']", text: /Not worked out/

    choice.update!(interest_status: "none")
    get zakat_report_past_years_path(year: AS_OF)
    assert_select "[data-testid='zakat-past-year-due']", text: /220\.900 JOD/
    assert_select "[data-testid='zakat-payment-status']", text: /Unpaid/
  end

  test "an older saved payment identifies its year during a gap even before the year was listed" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    payment = assessment.payments.create!(hawl_end_on: AS_OF, amount: 50, paid_on: TODAY)
    add_entry(@cash, date: AS_OF - 4, amount: 1_000)

    get zakat_report_past_years_path(year: AS_OF)
    assert_select "[data-testid='zakat-past-year']", text: /Hawl year ending 4 December 2026.*Needs review.*50\.000 JOD/m
    assert_select "[data-testid='zakat-unmatched-payments']", count: 0
    assert_equal AS_OF, payment.reload.hawl_end_on
  end

  test "the past-year chart keeps transfer days unknown and shows their verified amount after the entries align" do
    receiver = zakat_account("Transfer savings", opening: 0)
    zakat_report({ @cash => "all_mine", @usd => "all_mine", receiver => "all_mine" })
    transfer = confirmed_transfer(from: @cash, to: receiver, amount: 6_000, out_on: AS_OF - 1, in_on: AS_OF + 1)
    run_syncs(@cash, receiver)

    get zakat_report_past_years_path(year: AS_OF)
    assert_select "[data-testid='zakat-past-year-wealth']", text: /Not available yet/
    assert_select "[data-testid='zakat-past-year-due']", text: /Not worked out/
    chart = JSON.parse(css_select("[data-testid='zakat-past-year-chart'] [data-controller='zakat-hawl-chart']").sole["data-zakat-hawl-chart-data-value"])
    assert_nil chart["points"].find { |point| point["d"] == AS_OF.iso8601 }.fetch("w")

    transfer.inflow_transaction.entry.update!(date: AS_OF - 1)
    run_syncs(@cash, receiver)
    get zakat_report_past_years_path(year: AS_OF)
    assert_select "[data-testid='zakat-past-year-wealth']", text: /8,836\.000 JOD/
    assert_select "[data-testid='zakat-past-year-due']", text: /220\.900 JOD/
  end

  test "an unverified opening does not replace a remembered year with a later overlapping year" do
    report_on = AS_OF + 3
    seed_quote("USD", on: report_on, rate: "0.709")
    seed_gold_for_nisab(7_000, on: report_on, series: false)
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" }, as_of: report_on)
    get zakat_report_past_years_path(year: AS_OF)
    assert_select "[data-testid='zakat-past-year-due']", text: /220\.900 JOD/

    assessment.choice_for(@cash).update!(ownership_effective_on: HAWL_START + 1)
    get zakat_report_past_years_path(year: AS_OF)
    assert_select "[data-testid='zakat-year-option']", count: 1
    assert_select "[data-testid='zakat-year-option'][aria-current=true]", text: /Year to 4 December 2026.*Needs review/m
    assert_select "[data-testid='zakat-past-year-due']", text: /Not worked out/
  end

  test "each thing to review is its own row with its button, and what is verified so far sits under the list" do
    zakat_report({ @cash => "all_mine", @usd => {} }, coverage: false)
    get zakat_report_path

    assert_select "[data-testid='zakat-reasons'] > li[data-testid='zakat-reason'].rounded-lg.bg-surface-inset", minimum: 2
    assert_select "[data-testid='zakat-reasons'].divide-y", count: 0
    assert_select "[data-testid='zakat-reason'] a", text: "Review cash coverage"
    assert_select "[data-testid='zakat-reasons'] ~ [data-testid='zakat-partial']", text: /Verified so far\s+6,000\.000 JOD/
  end

  test "the report date can be set in the Hijri calendar and is saved as one date" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    patch zakat_report_date_path, params: { zakat_assessment: { as_of_date_calendar: "hijri", as_of_date_hijri_year: "1448", as_of_date_hijri_month: "6", as_of_date_hijri_day: "20" } }
    assert_equal Date.new(2026, 12, 1), zakat_user.zakat_assessment.reload.as_of_date

    patch zakat_report_date_path, params: { zakat_assessment: { as_of_date_calendar: "hijri", as_of_date_hijri_year: "1448", as_of_date_hijri_month: "2", as_of_date_hijri_day: "30" } }
    assert_response :unprocessable_entity

    get zakat_report_date_preview_path(frame: "p", date_calendar: "gregorian", date: "2026-12-04")
    assert_includes response.body, "4 December 2026 (23 Jumada al-Akhirah 1448 AH)"
  end

  test "a report saved by the earlier version is converted on the next visit" do
    assessment = ZakatAssessment.create!(user: zakat_user, as_of_date: AS_OF)
    assessment.update_columns(inputs_version: 1, currency: "JOD", account_ids: [ @cash.id ])

    get zakat_report_path
    assert_response :success
    assert_equal 2, assessment.reload.inputs_version
    assert_equal [ @cash.id ], assessment.included_account_ids
  end

  test "the old setup addresses lead to the report" do
    get "/reports/zakat/edit"
    assert_redirected_to "/reports/zakat"
  end
end

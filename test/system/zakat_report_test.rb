require "application_system_test_case"
require Rails.root.join("test/support/zakat_test_helper").to_s

# The report in a real browser: Reports → Zakat with cash accounts
# preselected, Account details with the share typed as a percentage and the
# JOD amount filled in by the server, the review list emptying as answers are
# saved, a property marked as held for sale, the estimate with ISO codes, and
# the phone layout. Balances come from the real sync and rates from the cache,
# dated today (the browser shares the clock).
class ZakatReportTest < ApplicationSystemTestCase
  include ZakatTestHelper

  setup do
    ensure_tailwind_build
    zakat_user.family.update!(currency: "JOD")
    Account::MarketDataImporter.any_instance.stubs(:import_all)
    ZakatAssessment::Rates.stubs(:series_requests).returns([])
    today = Date.current
    @cash = zakat_account("Cash JOD", opening: 6_000, opened_on: today - 400)
    @usd = zakat_account("Savings USD", opening: 4_000, currency: "USD", subtype: "savings", opened_on: today - 400)
    @land = zakat_asset("Land for sale", value: 2_000, opened_on: today - 400)
    seed_quote("USD", on: today, rate: "0.709")
    seed_series("USD", rate: "0.709", from: today - 410, to: today)
    seed_series("XAU", rate: gold_per_ounce_for(7_000), from: today - 410, to: today)
    seed_quote("XAU", on: today, rate: gold_per_ounce_for(7_000))
    sign_in zakat_user
  end

  def set_privacy_mode(active)
    toggle = find("button[data-action='click->privacy-mode#toggle']", match: :first)
    toggle.send_keys(:enter) if toggle["aria-pressed"] != active.to_s
    assert_selector "html#{active ? '.privacy-mode' : ':not(.privacy-mode)'}", visible: :all
  end

  def tab_to(selector)
    80.times do
      return if page.evaluate_script("document.activeElement.matches(#{selector.to_json})")

      page.driver.browser.action.send_keys(:tab).perform
    end
    flunk "Keyboard could not reach #{selector}"
  end

  def assert_privacy_filter(selector, active: true)
    element = find(selector, visible: :all, match: :first)
    expected = active ? "blur(8px)" : "none"
    wait_until { element.evaluate_script("getComputedStyle(this.closest('.privacy-sensitive') || this).filter") == expected }
    assert_equal expected, element.evaluate_script("getComputedStyle(this.closest('.privacy-sensitive') || this).filter")
  end

  test "date save feedback survives an intervening GET and concurrent refresh morphs" do
    report_on = Date.current
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" }, as_of: report_on)
    assessment.account_choices.create!(account: @land, included: false, purpose: "personal")
    earlier = report_on - 2
    visit zakat_report_past_years_path
    click_on "Back to Zakat"
    click_on "Change date"
    within "[data-testid=zakat-date-form]" do
      fill_in "Date", with: earlier
    end
    page.execute_script(<<~JS)
      const intercept = (event) => {
        if (event.target.action !== "redirect") return;
        document.removeEventListener("turbo:before-stream-render", intercept);
        const render = event.detail.render;
        event.detail.render = async (stream) => {
          await (await fetch(#{zakat_report_path.to_json}, { cache: "no-store" })).text();
          window.zakatInterveningRead = true;
          return render(stream);
        };
      };
      document.addEventListener("turbo:before-stream-render", intercept);
      Turbo.renderStreamMessage('<turbo-stream action="refresh"></turbo-stream>');
    JS
    within("[data-testid=zakat-date-form]") { click_on "Save date" }
    assert_current_path zakat_report_path
    assert_selector "[data-testid=zakat-as-of]", text: earlier.strftime("%-d %B %Y")
    assert_equal earlier, assessment.reload.as_of_date
    refute assessment.coverage_confirmed?
    assert page.evaluate_script("window.zakatInterveningRead === true")
    assert_text "Assessment date changed."
    page.execute_script(<<~JS)
      window.zakatFeedbackMorphed = false;
      document.addEventListener("turbo:morph", () => { window.zakatFeedbackMorphed = true; }, { once: true });
      Turbo.renderStreamMessage('<turbo-stream action="refresh"></turbo-stream>');
    JS
    wait_until { page.evaluate_script("window.zakatFeedbackMorphed") }
    assert page.evaluate_script("window.zakatFeedbackMorphed")
    assert_selector "#zakat-save-feedback[role=status]", text: "Assessment date changed."
  end

  test "the nearby calculation primary action and source disclosure work with a keyboard on desktop and phone" do
    today = Date.current
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" }, as_of: today)
    assessment.account_choices.create!(account: @land, included: false, purpose: "personal")
    due_on = assessment.hijri_anniversary(today - 400)
    fields = %w[as_of_date coverage_confirmed_on coverage_confirmed_account_ids debts_confirmed_on debts_confirmed_fingerprint]
    saved = assessment.reload.attributes.slice(*fields)
    [ [ 1400, 1000 ], [ 375, 812 ] ].each do |width, height|
      page.driver.browser.manage.window.resize_to(width, height)
      visit zakat_report_path
      within "[data-testid=zakat-result]" do
        assert_selector "[data-testid=zakat-calculation-summary]"
        assert_selector "[data-testid=zakat-primary-action]", count: 1
      end
      assert_no_selector "#zakat-inputs", visible: true
      tab_to("#zakat-details summary")
      find("#zakat-details summary").send_keys(:space)
      assert_selector "#zakat-inputs", text: "Why this is an estimate"
      assert_selector "#zakat-inputs", text: "Exchange rates and gold price"
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - document.documentElement.clientWidth"), :<=, 0
      if ENV["ZAKAT_SCREENSHOTS"].present?
        page.execute_script("document.getElementById('zakat-result').scrollIntoView()")
        page.save_screenshot(Rails.root.join("tmp/screenshots/task11_result_#{width}.png"))
      end
      visit zakat_report_path
      tab_to("[data-testid='zakat-primary-action']")
      find("[data-testid=zakat-primary-action]").send_keys(:enter)
      assert_current_path zakat_report_past_years_path(year: due_on.iso8601)
      assert_selector "#year-#{due_on.iso8601}"
      find_link("Back to Zakat").send_keys(:enter)
      assert_current_path zakat_report_path
      assert_equal saved, assessment.reload.attributes.slice(*fields)
    end
  end

  test "privacy mode masks report and payment amounts through desktop mobile and keyboard navigation" do
    today = Date.current
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" }, as_of: today)
    assessment.account_choices.create!(account: @land, included: false, purpose: "personal")
    end_on = assessment.hijri_anniversary(today - 400)
    assessment.payments.create!(hawl_end_on: end_on, amount: 50, paid_on: today)
    assessment.past_year_estimates.create!(hawl_end_on: end_on, wealth: 8_000, nisab: 7_000, basis: "8,000 JOD on statement")
    older = today - 800
    assessment.past_year_estimates.create!(hawl_end_on: older, wealth: 8_000, basis: "Partial statement")
    assessment.payments.create!(hawl_end_on: older, amount: 25, paid_on: today)
    saved = [ assessment.payments.order(:id).map(&:attributes), assessment.past_year_estimates.order(:id).map(&:attributes) ]

    [ [ 1400, 1000 ], [ 375, 812 ] ].each do |width, height|
      page.driver.browser.manage.window.resize_to(width, height)
      visit zakat_report_path
      set_privacy_mode(true)
      assert_privacy_filter("[data-testid=zakat-amount]")
      assert_privacy_filter("[data-testid=zakat-nisab-amount] dd")
      chart = find("[data-zakat-hawl-chart-target=canvas] svg")
      chart.send_keys(:arrow_left)
      assert_selector ".chart-tooltip", text: "Wealth before debts"
      assert_privacy_filter(".chart-tooltip")
      assert_privacy_filter("svg g.privacy-sensitive")

      click_on "Review past years"
      assert_selector "html.privacy-mode", visible: :all
      assert_privacy_filter("[data-testid=zakat-payment-totals]")
      assert_privacy_filter("[data-testid=zakat-past-year-due] dd")
      assert_privacy_filter("[data-testid=zakat-past-year-nisab] dd")
      input = find("input[name='zakat_payment[amount]']")
      assert_privacy_filter("input[name='zakat_payment[amount]']")
      assert_equal "auto", input.evaluate_script("getComputedStyle(this).pointerEvents")
      input.set("17.25")
      assert_equal "17.25", input.value
      assert_button "Record payment", disabled: false

      click_on "Year to #{older.strftime('%-d %B %Y')}"
      assert_privacy_filter("[data-testid=zakat-payment-status] .privacy-sensitive")
      assert_privacy_filter("[data-testid=zakat-payment-totals]")
      page.refresh
      assert_selector "html.privacy-mode", visible: :all
      assert_privacy_filter("[data-testid=zakat-payment-totals]")
      set_privacy_mode(false)
      assert_privacy_filter("[data-testid=zakat-payment-totals]", active: false)
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - document.documentElement.clientWidth"), :<=, 0
    end
    assert_equal saved, [ assessment.payments.order(:id).map(&:attributes), assessment.past_year_estimates.order(:id).map(&:attributes) ]
  end

  test "an empty report offers saved years with usable desktop mobile and keyboard links" do
    [ @cash, @usd, @land ].each(&:destroy!)
    visit zakat_report_path
    assert_selector "[data-testid=zakat-empty]"
    assert_no_selector "[data-testid=zakat-past-years-link]"
    assessment = zakat_user.reload.zakat_assessment
    older, newer = Date.current - 800, Date.current - 400
    [ older, newer ].each do |end_on|
      assessment.past_year_estimates.create!(hawl_end_on: end_on, wealth: 8_000, nisab: 7_000, basis: "Saved statement")
    end
    assessment.payments.create!(hawl_end_on: older, amount: 50, paid_on: Date.current)
    saved = [ assessment.payments.map(&:attributes), assessment.past_year_estimates.order(:id).map(&:attributes) ]

    [ [ 1400, 1000 ], [ 375, 812 ] ].each do |width, height|
      page.driver.browser.manage.window.resize_to(width, height)
      visit zakat_report_path
      assert_selector "[data-testid=zakat-empty] [data-testid=zakat-past-years-link]", count: 1
      tab_to("[data-testid='zakat-past-years-link']")
      find("[data-testid=zakat-past-years-link]").send_keys(:enter)
      assert_current_path zakat_report_past_years_path
      earlier_path = zakat_report_past_years_path(year: older.iso8601)
      selector = "a[data-testid='zakat-year-option'][href='#{earlier_path}']"
      tab_to(selector)
      find(selector).send_keys(:enter)
      assert_current_path earlier_path
      assert_selector "[data-testid=zakat-year-panel]", text: "Paid: 50.000 JOD"
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - document.documentElement.clientWidth"), :<=, 0
      find_link("Back to Zakat").send_keys(:enter)
      assert_current_path zakat_report_path
      assert_selector "[data-testid=zakat-empty]"
    end
    assert_equal saved, [ assessment.payments.map(&:attributes), assessment.past_year_estimates.order(:id).map(&:attributes) ]
  end

  test "answers account and property details on the report and reaches an estimate in JOD" do
    visit reports_path
    click_on "Zakat"

    within "[data-testid=zakat-result]" do
      assert_text "Review needed"
      assert_text "Set how much of Savings USD is yours."
    end
    assert_selector "[data-testid=zakat-account-row]", count: 2

    click_on "Savings USD"
    within "[data-testid=zakat-account-form]" do
      fill_in "My share (%)", with: "40"
      assert_text "1,134.400 JOD"
      assert_field "Your share (JOD)", with: "1134.4"
      choose "zakat_account_choice_interest_status_none"
      click_on "Save"
    end
    assert_text "Savings USD updated."
    within "[data-testid=zakat-result]" do
      assert_no_text "Savings USD"
    end

    click_on "Cash JOD"
    within "[data-testid=zakat-account-form]" do
      fill_in "Your share (JOD)", with: "6000"
      assert_text "100%"
      assert_field "My share (%)", with: "100"
      choose "zakat_account_choice_interest_status_none"
      click_on "Save"
    end
    assert_text "Cash JOD updated."

    within "[data-testid=zakat-assets]" do
      click_on "Set purpose"
    end
    within "[data-testid=zakat-asset-form]" do
      choose "zakat_account_choice_purpose_trade"
      fill_in "My share (%)", with: "50"
      click_on "Save"
    end
    within "[data-testid=zakat-assets]" do
      assert_text "1,000.000 JOD"
    end

    click_on "Yes, it's all here"
    click_on "Yes, that's all"

    within "[data-testid=zakat-result]" do
      assert_text "Estimated Zakat"
      assert_text "203.360 JOD" # (6,000 + 1,134.4 + 1,000) × 2.5%
    end
    within "[data-testid=zakat-nisab]" do
      assert_text "Above Nisab"
      assert_text "Wealth breakdown"
      assert_selector "[data-testid=zakat-nisab-percent]", text: "116%" # 8,134.4 of a 7,000 Nisab
      assert_selector "[data-testid=zakat-nisab-part-cash]", text: /Cash\s+7,134\.400 JOD/
      assert_selector "[data-testid=zakat-nisab-part-held]", text: /Assets held for sale\s+1,000\.000 JOD/
      assert_selector "svg circle[data-part]", count: 2, visible: :all
      assert_selector "[data-testid=zakat-nisab-eligible]", text: /Eligible wealth\s+8,134\.400 JOD/
      assert_selector "[data-testid=zakat-nisab-amount]", text: /Nisab threshold\s+7,000\.000 JOD/
      assert_selector "[data-testid=zakat-nisab-difference]", text: /Above Nisab by\s+1,134\.400 JOD/
      assert_text "Gold-based estimate"
    end
    within "[data-testid=zakat-result]" do
      assert_selector "[data-testid=zakat-calc-base]", text: /Eligible wealth\s+8,134\.400 JOD/
      assert_selector "[data-testid=zakat-calc-zakat]", text: /Zakat at 2\.5%\s+203\.360 JOD/
      assert_selector "[data-testid=zakat-primary-action]", count: 1
    end
    within "[data-testid=zakat-details]" do
      assert_text "Inputs and methodology"
      assert_selector "[data-testid=zakat-inputs]", visible: :hidden # behind "See inputs and sources"
    end
    # Review past years: once, beside the day-by-day chart.
    assert_selector "[data-testid=zakat-past-years-link]", count: 1
    within("[data-testid=zakat-hawl-chart]") { assert_link "Review past years", href: zakat_report_past_years_path }
    assert_no_text "PS-CASH-V1"

    # The day-by-day chart draws, and the keyboard moves its readout.
    chart = find("[data-zakat-hawl-chart-target=canvas] svg")
    assert_selector "[data-zakat-hawl-chart-target=canvas] svg path", minimum: 3
    # The report date (solid) and the Hawl's completion (dashed) read apart, each with its date.
    within("[data-zakat-hawl-chart-target=canvas]") do
      assert_selector "svg text", text: /\AReport date · \d{1,2} [A-Z][a-z]{2} \d{4}\z/
      assert_selector "svg text", text: /\AHawl completes · \d{1,2} [A-Z][a-z]{2} \d{4}\z/
      assert_selector "svg line[stroke-dasharray='4 3']", minimum: 1, visible: :all # a vertical hairline has no width
    end
    chart.send_keys(:arrow_left)
    within "[data-testid=zakat-hawl-chart]" do
      assert_selector ".chart-tooltip", text: "Wealth before debts"
      assert_selector ".chart-tooltip", text: "Above Nisab by"
    end

    page.driver.browser.manage.window.resize_to(375, 812)
    visit zakat_report_path
    assert_text "Estimated Zakat"
    overflow = page.evaluate_script("document.documentElement.scrollWidth - document.documentElement.clientWidth")
    assert_operator overflow, :<=, 0, "the report must not scroll sideways on a phone"
    within("[data-testid=zakat-nisab]") do
      assert_selector "[data-testid=zakat-nisab-percent]", text: "116%"
      assert_selector "[data-testid=zakat-nisab-difference]", text: /Above Nisab by\s+1,134\.400 JOD/
    end
  end

  test "the Nisab card and How this was calculated read clearly below Nisab and when the report is incomplete" do
    @land_choice = ->(report) { report.account_choices.create!(account: @land, included: false, purpose: "personal") }
    shots = ENV["ZAKAT_SCREENSHOTS"].present?

    # Below Nisab: only 1% of the cash is the user's.
    report = zakat_report({ @cash => { share_percent: 1 }, @usd => { share_percent: 0 } }, as_of: Date.current)
    @land_choice.(report)
    [ [ 1400, 1000, "desktop" ], [ 375, 812, "phone" ] ].each do |width, height, name|
      page.driver.browser.manage.window.resize_to(width, height)
      visit zakat_report_path
      within "[data-testid=zakat-nisab]" do
        assert_text "Below Nisab"
        assert_selector "[data-testid=zakat-nisab-percent]", text: "0%" # 60 of 7,000
        assert_selector "[data-testid=zakat-nisab-difference]", text: /Short of Nisab by\s+6,940\.000 JOD/
      end
      within("[data-testid=zakat-result]") { assert_selector "[data-testid=zakat-calc-zakat]", text: /None \(below Nisab\)/ }
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - document.documentElement.clientWidth"), :<=, 0
      if shots
        page.execute_script("document.getElementById('zakat-nisab').scrollIntoView()")
        page.save_screenshot(Rails.root.join("tmp/screenshots/zakat_below_nisab_#{name}.png"))
      end
    end

    # Incomplete: the USD account's share isn't set.
    report = zakat_report({ @cash => "all_mine", @usd => { share_percent: nil } }, as_of: Date.current)
    @land_choice.(report)
    [ [ 1400, 1000, "desktop" ], [ 375, 812, "phone" ] ].each do |width, height, name|
      page.driver.browser.manage.window.resize_to(width, height)
      visit zakat_report_path
      within "[data-testid=zakat-nisab]" do
        assert_text "Comparison unavailable"
        assert_selector "[data-testid=zakat-nisab-percent]", text: "—"
        assert_selector "[data-testid=zakat-nisab-missing]", text: /Missing: Set how much of Savings USD is yours\./
        assert_link "Set share"
      end
      within "[data-testid=zakat-result]" do
        assert_selector "[data-testid=zakat-calc-cash]", text: /Cash\s+Not known yet/
        assert_selector "[data-testid=zakat-reasons]", text: /Set how much of Savings USD is yours\./
        assert_link "Set share"
      end
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - document.documentElement.clientWidth"), :<=, 0
      if shots
        page.execute_script("document.getElementById('zakat-nisab').scrollIntoView()")
        page.save_screenshot(Rails.root.join("tmp/screenshots/zakat_incomplete_#{name}.png"))
        page.execute_script("document.getElementById('zakat-details').scrollIntoView()")
        page.save_screenshot(Rails.root.join("tmp/screenshots/zakat_incomplete_details_#{name}.png"))
      end
    end
  end

  test "Add cash held elsewhere saves through Sure's Add account flow and comes back to the report" do
    visit zakat_report_path
    within("#zakat-accounts") { click_on "Add cash held elsewhere", match: :first } # the section header's button
    within "#modal" do
      click_on "Cash"
      click_on "Enter account balance"
      fill_in "Account name", with: "Cash at home"
      fill_in "account[balance]", with: "750"
      find("form [type=submit]").click
    end

    assert_current_path zakat_report_path
    within "[data-testid=zakat-new-accounts]" do
      assert_text "Cash at home"
      click_on "Add"
    end
    within "[data-testid=zakat-account-rows]" do
      assert_text "Cash at home"
    end
    assert_no_selector "[data-testid=zakat-new-accounts]", text: "Cash at home"
    assert zakat_user.family.accounts.find_by!(name: "Cash at home").manual?
  end

  test "browsing historical Hawl years leaves confirmations in place until the report date is explicitly changed" do
    report_on = Date.current
    start = report_on - 800
    with_test_publication(7_000, from: start, to: report_on)
    savings = zakat_account("Long-term savings", opening: 9_000, opened_on: start)
    assessment = zakat_report({ savings => "all_mine", @cash => { included: false }, @usd => { included: false } }, as_of: report_on)
    assessment.account_choices.create!(account: @land, included: false, purpose: "personal")
    first_due = assessment.hijri_anniversary(start)
    second_due = assessment.hijri_anniversary(start, 2)
    earlier_path = zakat_report_past_years_path(year: first_due.iso8601)
    completion_path = zakat_report_past_years_path(year: second_due.iso8601)
    fields = %w[as_of_date coverage_confirmed_on coverage_confirmed_account_ids debts_confirmed_on debts_confirmed_fingerprint]
    saved_report = assessment.reload.attributes.slice(*fields)
    assert_equal [ report_on, report_on ], saved_report.values_at("coverage_confirmed_on", "debts_confirmed_on")

    visit zakat_report_path
    within("[data-testid=zakat-result]") { click_on "View that date" }
    assert_current_path completion_path
    assert_selector "#year-#{second_due.iso8601}"
    assert_selector "[data-testid=zakat-payment-cutoff]", text: "through #{report_on.strftime('%-d %B %Y')}"

    within "[data-testid=zakat-year-switcher]" do
      find("a[href='#{earlier_path}']").click
    end
    assert_current_path earlier_path
    assert_selector "#year-#{first_due.iso8601}"
    assert_selector "[data-testid=zakat-payment-cutoff]", text: "through #{report_on.strftime('%-d %B %Y')}"
    assert_equal saved_report, assessment.reload.attributes.slice(*fields)

    go_back
    assert_current_path completion_path
    assert_selector "#year-#{second_due.iso8601}"
    click_on "Back to Zakat"
    assert_current_path zakat_report_path
    assert_selector "[data-testid=zakat-as-of]", text: report_on.strftime("%-d %B %Y")
    assert_no_selector "html[data-turbo-preview], html[aria-busy=true]", visible: :all
    assert_equal saved_report, assessment.reload.attributes.slice(*fields)

    click_on "Change date"
    within "[data-testid=zakat-date-form]" do
      assert_field "Date", with: report_on.iso8601
      fill_in "Date", with: first_due
      assert_field "Date", with: first_due.iso8601
      click_on "Save date"
    end
    assert_text "Assessment date changed."
    assert_selector "[data-testid=zakat-as-of]", text: first_due.strftime("%-d %B %Y")
    assert_equal first_due, assessment.reload.as_of_date
    refute assessment.coverage_confirmed?
    refute assessment.debts_confirmed?(saved_report.fetch("debts_confirmed_fingerprint"))
  end
end

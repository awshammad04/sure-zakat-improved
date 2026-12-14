# Synthetic data for demonstrating the Zakat report (docs/zakat/demo-runbook.md).
#
# Creates its own small family, apart from the default demo, so the report
# shows only what it is about:
#   - zakat@example.com (admin) owns three manual cash accounts in JOD, USD
#     and ILS, and a JOD credit card with a statement cycle;
#   - zakat.partner@example.com owns a JOD savings account shared with the
#     admin with full control, which the admin's report must never count (a
#     share grant is not ownership).
# The year of cash reaches Nisab in December 2025, dips below it in May 2026
# with cash remaining, and the card has a bill due and unpaid in late
# November 2026. Before that, an "Old savings account" (January 2023 to
# September 2025) gives Review past years two completed Hawl years of its
# own, one paid in full and one partly paid, before it is emptied and that
# chain of years ends; with the report, two earlier years are the user's
# documented estimates (one below Nisab, one without a Nisab figure). Everything goes through Sure's normal paths
# (Account.create_and_sync, entries) and the worker builds the balances.
# Every figure and name is synthetic; none is a person's financial record.
class Demo::ZakatGenerator
  EMAIL = "zakat@example.com".freeze
  PARTNER_EMAIL = "zakat.partner@example.com".freeze
  PASSWORD = "Password1!".freeze
  FAMILY_NAME = "Zakat demo family".freeze

  OPENING_DATE = Date.new(2025, 11, 20)
  HAWL_START = Date.new(2025, 12, 10)
  REPORT_DATE = Date.new(2026, 11, 29)
  SAVINGS_OPENED = Date.new(2023, 1, 15)

  attr_reader :family, :user, :partner

  # Idempotent: an existing demo family is reused and nothing is duplicated.
  def generate!(with_report: false)
    accounts = ActiveRecord::Base.transaction do
      @family = Family.find_by(name: FAMILY_NAME) || create_family
      @user = family.users.find_by!(email: EMAIL)
      @partner = family.users.find_by!(email: PARTNER_EMAIL)

      current = account("Current account", "JOD", 3_000, subtype: "checking")
      savings = account("Family savings", "USD", 4_000, subtype: "savings")
      wallet = account("Shekel wallet", "ILS", 1_000, subtype: "checking")
      card = card_account
      partner_savings = account("Partner savings", "JOD", 5_000, subtype: "savings", owner: partner)
      partner_savings.account_shares.find_or_initialize_by(user: user).update!(permission: "full_control")
      home = asset("Home", "Property", 85_000, subtype: "apartment")
      land = asset("Land plot for sale", "Property", 12_000, subtype: "plot")
      car = asset("Family car", "Vehicle", 9_000)
      old_savings = account("Old savings account", "JOD", 6_500, subtype: "savings", opened_on: SAVINGS_OPENED)

      if current.entries.where(entryable_type: "Transaction").none?
        add_transaction(current, HAWL_START, -6_000, "Year-end bonus")        # the pool reaches Nisab
        add_transaction(current, Date.new(2026, 5, 10), 3_000, "Car repair")  # below Nisab, cash remains
        add_transaction(card, Date.new(2026, 10, 20), 100, "Pharmacy")        # billed 5 Nov, due 25 Nov
        Account::ReconciliationManager.new(land).reconcile_balance(balance: 14_000, date: Date.new(2026, 10, 1)) # revalued
      end
      if old_savings.entries.where(entryable_type: "Transaction").none?
        add_transaction(old_savings, Date.new(2023, 6, 15), -1_100, "Bonus saved")      # 7,600 at the first anniversary
        add_transaction(old_savings, Date.new(2024, 1, 10), 190, "Zakat paid")          # 2.5% of 7,600
        add_transaction(old_savings, Date.new(2024, 5, 1), -1_390, "Bonus saved")       # 8,800 at the second
        add_transaction(old_savings, Date.new(2025, 1, 5), 100, "Zakat paid (part)")    # 100 of 220
        add_transaction(old_savings, Date.new(2025, 9, 1), 8_700, "Home renovation")    # all gone: that chain ends
      end

      create_report(current, savings, wallet, home, land, car, old_savings) if with_report && user.zakat_assessment.nil?
      [ current, savings, wallet, card, partner_savings, home, land, car, old_savings ]
    end

    accounts.each(&:sync_later)
    accounts
  end

  private
    def create_family
      # The walkthrough pairs a USD family with an existing JOD report.
      family = Family.create!(name: FAMILY_NAME, currency: "USD", locale: "en", country: "PS",
                              timezone: "Asia/Hebron", date_format: "%m-%d-%Y")
      family.users.create!(email: EMAIL, first_name: "Demo", last_name: "User", role: "admin",
                           password: PASSWORD, onboarded_at: Time.current)
      family.users.create!(email: PARTNER_EMAIL, first_name: "Demo", last_name: "Partner", role: "member",
                           password: PASSWORD, onboarded_at: Time.current)
      family
    end

    def account(name, currency, opening, subtype:, owner: user, opened_on: OPENING_DATE)
      family.accounts.find_by(name: name, owner: owner) ||
        Account.create_and_sync(
          { family: family, owner: owner, name: name, balance: opening, currency: currency,
            accountable_type: "Depository", accountable_attributes: { subtype: subtype } },
          opening_balance_date: opened_on, skip_initial_sync: true
        )
    end

    def asset(name, type, value, subtype: nil)
      family.accounts.find_by(name: name, owner: user) ||
        Account.create_and_sync(
          { family: family, owner: user, name: name, balance: value, currency: "JOD",
            accountable_type: type, accountable_attributes: { subtype: subtype }.compact },
          opening_balance_date: OPENING_DATE, skip_initial_sync: true
        )
    end

    def card_account
      family.accounts.find_by(name: "Visa card", owner: user) ||
        Account.create_and_sync(
          { family: family, owner: user, name: "Visa card", balance: 0, currency: "JOD",
            accountable_type: "CreditCard",
            accountable_attributes: { subtype: "credit_card", statement_close_day: 5, due_day: 25 } },
          opening_balance_date: OPENING_DATE, skip_initial_sync: true
        )
    end

    # Positive amounts are outflows (or charges on a card), negative are
    # inflows, as everywhere in Sure.
    def add_transaction(account, date, amount, name)
      account.entries.create!(date: date, amount: amount, currency: account.currency, name: name, entryable: Transaction.new)
    end

    # The finished state: every question answered, for a quick check. The
    # live demo starts without it and answers the questions on screen.
    def create_report(current, savings, wallet, home, land, car, old_savings)
      assessment = ZakatAssessment.start_for!(user, calculation_currency: "JOD")
      assessment.update!(as_of_date: REPORT_DATE)
      { current => 100, savings => 40, wallet => 100, old_savings => 100 }.each do |account, percent|
        assessment.account_choices.find_by!(account: account).update!(share_percent: percent, interest_status: "none")
      end
      { home => "personal", car => "personal" }.each do |account, purpose|
        assessment.account_choices.create!(account: account, included: false, purpose: purpose)
      end
      assessment.account_choices.create!(account: land, included: false, purpose: "trade", share_percent: 50)
      record_past_years(assessment)
      assessment.reload.confirm_coverage!
    end

    # What the user has told the report about earlier years: the Zakat paid
    # for the Old savings account's two Hawl years (in full, then in part),
    # and two years before any record, from their own documents.
    def record_past_years(assessment)
      first, second = [ 1, 2 ].map { |years| assessment.hijri_anniversary(SAVINGS_OPENED, years) }
      assessment.payments.create!(hawl_end_on: first, amount: 190, paid_on: Date.new(2024, 1, 10), note: "Paid from the Old savings account")
      assessment.payments.create!(hawl_end_on: second, amount: 100, paid_on: Date.new(2025, 1, 5), note: "First part")
      assessment.past_year_estimates.create!(hawl_end_on: Date.new(2022, 12, 20), wealth: 3_200, debts: 0, nisab: 3_490,
                                             basis: "Bank statement for December 2022; Nisab from that day's gold price")
      assessment.past_year_estimates.create!(hawl_end_on: Date.new(2021, 12, 30), wealth: 5_000, debts: 0, nisab: nil,
                                             basis: "Family records of savings kept at home; the Nisab for that day isn't known yet")
    end
end

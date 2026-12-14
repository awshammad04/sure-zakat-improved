# Builds Zakat report scenarios through Sure's own paths: accounts via
# Account.create_and_sync, entries via Entry, transfers via Transfer, and
# balances only by running the real SyncJob (Account::Syncer and
# Balance::Materializer). Nothing writes to the balances table directly.
#
# Rates are deterministic: quotes are stored in the ZakatRateQuote cache the
# report reads, exactly as ZakatRatesJob would store a provider's answer, and
# no test calls the network.
module ZakatTestHelper
  include ActiveJob::TestHelper

  # All dates in these tests are on or before this day.
  TODAY = Date.new(2026, 12, 10)
  AS_OF = Date.new(2026, 12, 4)
  PMA = ZakatAssessment::RateSource::PMA_KEY
  # 23 Jumada al-Akhirah 1447: one Hijri year later is AS_OF, 23 Jumada
  # al-Akhirah 1448. Accounts open on this day by default, so the Hawl taken
  # from the records starts here and completes on AS_OF.
  HAWL_START = Date.new(2025, 12, 14)

  def setup_zakat_clock
    travel_to Time.zone.local(TODAY.year, TODAY.month, TODAY.day, 12)
    zakat_user.family.update!(currency: "JOD")
    # Keep native account sync from populating the test's provider fixtures.
    Account::MarketDataImporter.any_instance.stubs(:import_all)
    # Day-by-day prices count as fetched; tests about fetching unstub this.
    ZakatAssessment::Rates.stubs(:series_requests).returns([])
  end

  # A family with no other accounts, so nothing else lands in the report.
  def zakat_user
    users(:empty)
  end

  def zakat_account(name, opening:, opened_on: HAWL_START, subtype: "checking", currency: "JOD", owner: zakat_user, sync: true)
    account = Account.create_and_sync(
      {
        family: owner.family, owner: owner, name: name, balance: opening, currency: currency,
        accountable_type: "Depository", accountable_attributes: { subtype: subtype }
      },
      opening_balance_date: opened_on, skip_initial_sync: true
    )
    run_syncs(account) if sync
    account
  end

  def zakat_asset(name, value:, type: "Property", opened_on: HAWL_START, currency: "JOD", owner: zakat_user, sync: true)
    account = Account.create_and_sync(
      {
        family: owner.family, owner: owner, name: name, balance: value, currency: currency,
        accountable_type: type, accountable_attributes: (type == "Property" ? { subtype: "plot" } : {})
      },
      opening_balance_date: opened_on, skip_initial_sync: true
    )
    run_syncs(account) if sync
    account
  end

  def zakat_card(name, opened_on: Date.new(2025, 11, 1), close_day: 5, due_day: 25, currency: "JOD", owner: zakat_user)
    Account.create_and_sync(
      {
        family: owner.family, owner: owner, name: name, balance: 0, currency: currency,
        accountable_type: "CreditCard",
        accountable_attributes: { subtype: "credit_card", statement_close_day: close_day, due_day: due_day }
      },
      opening_balance_date: opened_on, skip_initial_sync: true
    )
  end

  def zakat_loan(name, balance:, opened_on: Date.new(2025, 11, 1), owner: zakat_user)
    Account.create_and_sync(
      {
        family: owner.family, owner: owner, name: name, balance: balance, currency: "JOD",
        accountable_type: "Loan", accountable_attributes: { subtype: "auto" }
      },
      opening_balance_date: opened_on, skip_initial_sync: true
    )
  end

  # Positive amounts are outflows (or card charges), negative inflows.
  def add_entry(account, date:, amount:, name: "Synthetic entry", currency: account.currency)
    account.entries.create!(date: date, amount: amount, currency: currency, name: name, entryable: Transaction.new)
  end

  # The clock moves a second first, so syncs keep a clear order by
  # created_at under the frozen test clock.
  def run_syncs(*accounts)
    travel 1.second
    perform_enqueued_jobs(only: SyncJob) do
      accounts.each(&:sync_later)
    end
  end

  def confirmed_transfer(from:, to:, amount:, out_on:, in_on:)
    outflow = add_entry(from, date: out_on, amount: amount, name: "Transfer out")
    inflow = add_entry(to, date: in_on, amount: -amount, name: "Transfer in")
    Transfer.create!(inflow_transaction: inflow.transaction, outflow_transaction: outflow.transaction, status: "confirmed")
  end

  # A provider's answer for `base` → JOD as the job would store it: "1 base =
  # rate JOD", published on `quoted_on`, asked for `on`.
  def seed_quote(base, on:, rate:, quoted_on: on, provider: PMA, target: "JOD")
    ZakatRateQuote.create!(provider: provider, base: base, quote: target, requested_on: on, quoted_on: quoted_on,
                           rate: BigDecimal(rate.to_s), status: "ok", observed: true, retrieved_at: Time.current)
  end

  # A day-by-day series (every other day) as the job's series fetch stores it.
  def seed_series(base, rate:, from: HAWL_START - 60, to: TODAY, target: "JOD")
    rows = (from..to).step(2).map do |day|
      { provider: "#{PMA}:series", base: base, quote: target, requested_on: day, quoted_on: day,
        rate: BigDecimal(rate.to_s), status: "ok", retrieved_at: Time.current, created_at: Time.current, updated_at: Time.current }
    end
    ZakatRateQuote.insert_all(rows)
  end

  def gold_per_ounce_for(nisab)
    BigDecimal(nisab.to_s) / ZakatAssessment::Nisab::GOLD_GRAMS * ZakatAssessment::Nisab::GRAMS_PER_TROY_OUNCE
  end

  # A gold quote that makes the gold-based Nisab come out at exactly `nisab`
  # JOD on `on`, and the same price day by day for the Hawl.
  def seed_gold_for_nisab(nisab, on: AS_OF, quoted_on: on, series: true)
    seed_series("XAU", rate: gold_per_ounce_for(nisab)) if series && !ZakatRateQuote.exists?(provider: "#{PMA}:series", base: "XAU")
    seed_quote("XAU", on: on, rate: gold_per_ounce_for(nisab), quoted_on: quoted_on)
  end

  # A test-only official publication of `amount` JOD for the dates given.
  def with_test_publication(amount, from: HAWL_START - 60, to: Date.new(2026, 12, 31))
    publication = ZakatAssessment::Nisab::Publication.new(
      key: "dar_al_ifta_1447", amount: BigDecimal(amount.to_s), currency: "JOD",
      published_on: from, decided_on: from, applies_from: from, applies_until: to,
      url: "https://example.com/test-publication", decision_url: "https://example.com/test-decision"
    )
    ZakatAssessment::Nisab.stubs(:publications).returns([ publication ])
    publication
  end

  SHARES = { "all_mine" => 100, "none_mine" => 0 }.freeze

  # A report with every question answered for `accounts` ({ account =>
  # answers }), so a test changes only what it is about. "all_mine" means
  # 100%, "none_mine" 0%.
  def zakat_report(accounts, user: zakat_user, as_of: AS_OF, coverage: true, debts: true, **attributes)
    ZakatAssessment.where(user: user).destroy_all
    assessment = ZakatAssessment.create!(user: user, as_of_date: as_of, **attributes)
    accounts.each do |account, answers|
      answers = { share_percent: SHARES.fetch(answers) } if answers.is_a?(String)
      answers ||= { share_percent: 100 }
      assessment.account_choices.create!({ account: account, included: true, interest_status: "none" }.merge(answers))
    end
    assessment.reload
    assessment.confirm_coverage! if coverage
    confirm_debts(assessment) if debts
    assessment.reload
  end

  def confirm_debts(assessment)
    assessment.confirm_debts!(evaluate(assessment).debts_fingerprint)
  end

  def evaluate(assessment, today: TODAY)
    assessment.reload.evaluation(today: today)
  end
end

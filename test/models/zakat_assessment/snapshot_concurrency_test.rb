require "test_helper"
require "timeout"
require Rails.root.join("test/support/zakat_test_helper").to_s

class ZakatAssessment::SnapshotConcurrencyTest < ActiveSupport::TestCase
  include ZakatTestHelper

  self.use_transactional_tests = false

  setup do
    setup_zakat_clock
    with_test_publication(7_000)
    @cash = zakat_account("Snapshot cash", opening: 9_000)
    @accounts = [ @cash ]
    @assessment = zakat_report({ @cash => "all_mine" }, as_of: AS_OF + 1, debts: false)
  end

  teardown do
    @assessment&.destroy!
    @accounts&.each(&:destroy!)
    ZakatRateQuote.where(base: "CHF", quote: "JOD", requested_on: AS_OF..(AS_OF + 2)).delete_all
  end

  test "a committed financial revision cannot change an in-flight report or its anniversaries" do
    land = zakat_asset("Snapshot land", value: 2_000)
    card = zakat_card("Snapshot card")
    @accounts.concat([ land, card ])
    @assessment.account_choices.create!(account: land, purpose: "trade", included: false, share_percent: 100)
    @assessment.debt_items.create!(kind: "manual", name: "CHF debt", amount: 100, currency: "CHF", due_on: AS_OF, share_percent: 100)
    add_entry(card, date: AS_OF - 43, amount: 300)
    run_syncs(card)
    seed_quote("CHF", on: AS_OF, rate: "0.90")
    seed_quote("CHF", on: AS_OF + 1, rate: "0.95")
    @assessment.account_choices.load

    read = -> { @assessment.evaluation(today: TODAY) }
    original = read_during_commit(/FROM "balances"/, read: read) do
      ZakatAssessment.transaction do
        updated = ZakatAssessment.find(@assessment.id)
        updated.account_choices.find_by!(account: @cash).update!(share_percent: 80)
        updated.set_rate_override("CHF", rate: BigDecimal("0.85"), on: AS_OF + 2, source_title: "Statement")
        updated.update!(as_of_date: AS_OF + 2)
        add_entry(@cash, date: AS_OF - 1, amount: 1_000)
        add_entry(card, date: AS_OF - 2, amount: -150)
        land.entries.find_by!(entryable_type: "Valuation").update!(amount: 3_000)
        [ @cash, card, land ].each { |account| Balance::Materializer.new(account, strategy: :forward).materialize_balances }
        ZakatRateQuote.find_by!(base: "CHF", quote: "JOD", requested_on: AS_OF).update!(rate: "1.10")
      end
    end

    assert_equal AS_OF + 1, original.as_of
    assert_equal BigDecimal("9000"), original.known_cash_total
    assert_equal BigDecimal("2000"), original.known_trade_total
    assert_equal BigDecimal("395"), original.known_debt_total
    assert_equal [ BigDecimal("11000"), BigDecimal("390"), BigDecimal("265.25") ],
                 original.past_years.sole.deconstruct_keys(nil).values_at(:wealth, :debts_total, :due)

    # The caller still has the old date and loaded choices, but a new read
    # uses the assessment row and choices from the new snapshot.
    updated = @assessment.evaluation(today: TODAY)
    assert_equal AS_OF + 2, updated.as_of
    assert_equal BigDecimal("6400"), updated.known_cash_total
    assert_equal BigDecimal("3000"), updated.known_trade_total
    assert_equal BigDecimal("235"), updated.known_debt_total
    assert_equal [ BigDecimal("9400"), BigDecimal("260"), BigDecimal("228.5") ],
                 updated.past_years.sole.deconstruct_keys(nil).values_at(:wealth, :debts_total, :due)
  end

  test "Past Years reads the old year and its records together while a correction commits" do
    @assessment.payments.create!(hawl_end_on: AS_OF, amount: 50, paid_on: AS_OF + 1)
    @assessment.past_year_estimates.create!(hawl_end_on: AS_OF, wealth: 8_000, nisab: 7_000, basis: "Statement")
    cycle = @assessment.evaluation(today: TODAY).hawl_info.cycle
    corrected_date = AS_OF + 1

    read = -> { @assessment.past_years_review(today: TODAY) }
    original = read_during_commit(/FROM "zakat_payments"/, read: read) do
      writer = ZakatAssessment.find(@assessment.id)
      writer.with_lock { assert writer.save_hawl_dates(cycle: cycle, due: corrected_date, use_calculated: false) }
    end

    assert_equal AS_OF, original.years.sole.end_on
    assert_equal [ AS_OF ], original.payments.keys
    assert_equal AS_OF, original.estimates.sole.hawl_end_on
    assert_equal({ corrected_date.iso8601 => HAWL_START.iso8601 }, @assessment.reload.known_hawl_year_dates)

    updated = @assessment.past_years_review(today: TODAY)
    assert_equal corrected_date, updated.years.sole.end_on
    assert_equal [ corrected_date ], updated.payments.keys
    assert_equal corrected_date, updated.estimates.sole.hawl_end_on
  end

  test "an evaluation cannot join a read committed transaction" do
    assert_raises ActiveRecord::TransactionIsolationError do
      ZakatAssessment.transaction(isolation: :read_committed) do
        @assessment.evaluation(today: TODAY)
      end
    end
  end

  test "the rates job calls providers outside its before and after snapshots" do
    @assessment.debt_items.create!(kind: "manual", name: "CHF debt", amount: 100, currency: "CHF", due_on: AS_OF + 1, share_percent: 100)
    provider = mock
    provider.expects(:fetch_exchange_rate).with do |from:, to:, date:|
      assert_equal [ "CHF", "JOD", AS_OF + 1 ], [ from, to, date ]
      ZakatAssessment.with_connection { |connection| refute connection.transaction_open? }
      true
    end.returns(Provider::Response.new(success?: true, data: Provider::ExchangeRateConcept::Rate.new(date: AS_OF + 1, from: "CHF", to: "JOD", rate: 1, observed: true), error: nil))
    source = ZakatAssessment::RateSource::Source.new(key: PMA, provider: provider)
    ZakatAssessment::RateSource.stubs(:default).returns(ZakatAssessment::RateSource.new(sources: [ source ]))
    Family.any_instance.expects(:broadcast_refresh).once

    ZakatRatesJob.perform_now(@assessment)
  end

  private
    def read_during_commit(sql, read:)
      ready, resume = Queue.new, Queue.new
      reader = Thread.new do
        ZakatAssessment.with_connection do |connection|
          read_thread = Thread.current
          paused = false
          listener = lambda do |*args|
            next if paused || Thread.current != read_thread || !sql.match?(args.last[:sql])

            paused = true
            ready << connection.select_value("SHOW transaction_isolation")
            resume.pop
          end
          ActiveSupport::Notifications.subscribed(listener, "sql.active_record", &read)
        end
      end

      assert_equal "repeatable read", Timeout.timeout(10) { ready.pop }
      Timeout.timeout(10) { yield }
      resume << true
      Timeout.timeout(10) { reader.value }
    ensure
      resume << true
      reader&.kill if reader&.alive?
      reader&.join
    end
end

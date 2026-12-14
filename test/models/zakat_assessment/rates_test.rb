require "test_helper"
require Rails.root.join("test/support/zakat_test_helper").to_s

# Dated rates into JOD (direction "1 unit = rate JOD"), read only from the
# cache, and the provider path that fills it. Providers are stubbed: no test
# calls the network.
class ZakatAssessment::RatesTest < ActiveSupport::TestCase
  include ZakatTestHelper

  Rate = Provider::ExchangeRateConcept::Rate

  setup do
    setup_zakat_clock
    @assessment = ZakatAssessment.create!(user: zakat_user, as_of_date: AS_OF)
  end

  def rates(today: TODAY)
    ZakatAssessment::Rates.new(@assessment, today: today)
  end

  test "JOD converts at exactly 1, without a quote" do
    quote = rates.quote("JOD", on: AS_OF)

    assert_equal :same, quote.status
    assert_equal BigDecimal("1"), quote.rate
  end

  test "a quote published on the date is used in its direction: 100 USD × 0.709 = 70.9 JOD" do
    seed_quote("USD", on: AS_OF, rate: "0.709")
    quote = rates.quote("USD", on: AS_OF)

    assert_equal :exact, quote.status
    refute quote.estimated?
    assert_equal BigDecimal("70.9"), quote.convert(BigDecimal("100"))
  end

  test "today uses the latest published quote within the window" do
    seed_quote("USD", on: TODAY, rate: "0.709", quoted_on: TODAY - 2)

    assert_equal :current, rates.quote("USD", on: TODAY).status
  end

  test "a past date with no quote of its own uses the last earlier one and is an estimate" do
    seed_quote("ILS", on: AS_OF, rate: "0.2177", quoted_on: AS_OF - 2)
    quote = rates.quote("ILS", on: AS_OF)

    assert_equal :prior, quote.status
    assert quote.estimated?
    assert quote.usable?
  end

  test "a quote older than the window is stale and never used" do
    seed_quote("USD", on: AS_OF, rate: "0.709", quoted_on: AS_OF - 6)
    quote = rates.quote("USD", on: AS_OF)

    assert_equal :stale, quote.status
    refute quote.usable?
    assert_nil quote.convert(BigDecimal("100"))
  end

  test "a missing quote is pending, never 1" do
    quote = rates.quote("EUR", on: AS_OF)

    assert_equal :pending, quote.status
    assert_nil quote.rate
    assert_equal [ [ "EUR", AS_OF, "JOD" ] ], rates.tap { |book| book.quote("EUR", on: AS_OF) }.missing
  end

  test "a pair no provider quotes is unsupported" do
    ZakatAssessment::RateSource.source_keys.each do |key|
      ZakatRateQuote.create!(provider: key, base: "XYZ", quote: "JOD", requested_on: AS_OF, status: "unsupported", retrieved_at: Time.current)
    end

    assert_equal :unsupported, rates.quote("XYZ", on: AS_OF).status
  end

  test "the user's dated rate with a source is used as an estimate" do
    @assessment.set_rate_override("EGP", rate: BigDecimal("0.0145"), on: AS_OF - 1, source_title: "Bank board", source_url: "https://example.com/rates")
    @assessment.save!
    quote = rates.quote("EGP", on: AS_OF)

    assert_equal :override, quote.status
    assert quote.estimated?
    assert_equal BigDecimal("0.0145"), quote.rate
  end

  test "a user's rate dated outside the window does not apply" do
    @assessment.set_rate_override("EGP", rate: BigDecimal("0.0145"), on: AS_OF - 20, source_title: "Old board")
    @assessment.save!

    assert_equal :pending, rates.quote("EGP", on: AS_OF).status
  end

  test "daily rates carry a published quote forward only within the window" do
    seed_quote("USD", on: Date.new(2026, 11, 2), rate: "0.709")
    daily = rates.daily_quotes("USD", from: Date.new(2026, 11, 1), to: Date.new(2026, 11, 10))

    refute daily.fetch(Date.new(2026, 11, 1)).usable?
    assert_equal BigDecimal("0.709"), daily.fetch(Date.new(2026, 11, 2)).rate
    assert_equal BigDecimal("0.709"), daily.fetch(Date.new(2026, 11, 7)).rate
    refute daily.fetch(Date.new(2026, 11, 8)).usable?
  end

  test "single and batch resolution agree before, during, and after a manual rate's effective dates" do
    entered_on = AS_OF - 4
    seed_series("USD", rate: "0.71", from: entered_on - 2, to: entered_on + 6)
    @assessment.set_rate_override("USD", rate: BigDecimal("0.80"), on: entered_on,
                                  source_title: "Statement", source_url: "https://example.com/statement")
    @assessment.save!
    book = rates
    daily = assert_queries_match(/FROM "zakat_rate_quotes"/, count: 1) do
      book.daily_quotes("USD", from: entered_on - 1, to: entered_on + 6)
    end

    assert_empty book.missing
    single = rates
    daily.each_key do |date|
      assert_equal single.quote("USD", on: date), daily.fetch(date)
    end
    (entered_on..entered_on + 5).each do |date|
      assert_equal [ :override, BigDecimal("0.80"), entered_on, "Statement", "https://example.com/statement" ],
        daily.fetch(date).deconstruct_keys(nil).values_at(:status, :rate, :quoted_on, :source_title, :source_url)
    end
    [ entered_on - 1, entered_on + 6 ].each do |date|
      assert_predicate daily.fetch(date), :series?
      assert_predicate daily.fetch(date), :estimated?
      assert_equal BigDecimal("0.71"), daily.fetch(date).rate
    end
    assert_no_queries_match(/FROM "zakat_rate_quotes"/) do
      book.quote("USD", on: entered_on + 6)
      assert_equal [ [ "USD", entered_on + 6, "JOD" ] ], book.missing
    end
  end

  # --- The provider path ---------------------------------------------------

  class FakeProvider
    def initialize(single: nil, series: nil)
      @single = single
      @series = series
      @calls = []
    end

    attr_reader :calls

    def fetch_exchange_rate(from:, to:, date:)
      @calls << [ from, to, date ]
      @single.call(from, to, date)
    end

    def fetch_exchange_rates(from:, to:, start_date:, end_date:)
      @series.call(from, to, start_date, end_date)
    end
  end

  def provider_rate(observed: true, **attributes)
    Rate.new(**attributes, observed: observed)
  end

  def ok(data) = Provider::Response.new(success?: true, data: data, error: nil)

  def failed(status: nil)
    details = status && { status: status, message: "test" }.to_json
    Provider::Response.new(success?: false, data: nil, error: Provider::Error.new("provider failed", details: details))
  end

  def source_with(*providers)
    sources = providers.each_with_index.map { |provider, index| ZakatAssessment::RateSource::Source.new(key: index.zero? ? PMA : "frankfurter", provider: provider) }
    ZakatAssessment::RateSource.new(sources: sources)
  end

  test "stores the provider's quote with the date it was published" do
    provider = FakeProvider.new(single: ->(from, to, _date) { ok(provider_rate(date: AS_OF - 2, from: from, to: to, rate: 0.709)) })
    record = source_with(provider).fetch(base: "USD", quote: "JOD", on: AS_OF)

    assert record.ok?
    assert_equal AS_OF - 2, record.quoted_on
    assert_equal BigDecimal("0.709"), record.rate
    assert_equal PMA, record.provider
    assert_equal [ [ "USD", "JOD", AS_OF ] ], provider.calls
  end

  test "a future-dated or non-positive answer is stored as invalid and never used" do
    future = FakeProvider.new(single: ->(from, to, _date) { ok(provider_rate(date: AS_OF + 1, from: from, to: to, rate: 0.709)) })
    zero = FakeProvider.new(single: ->(from, to, date) { ok(provider_rate(date: date, from: from, to: to, rate: 0)) })

    assert_equal "invalid", source_with(future).fetch(base: "USD", quote: "JOD", on: AS_OF).status
    assert_equal "invalid", source_with(zero).fetch(base: "ILS", quote: "JOD", on: AS_OF).status
    refute rates.quote("USD", on: AS_OF).usable?
  end

  test "a mismatched pair and a same-day derived rate cannot supply exact Zakat evidence" do
    refute ZakatRateQuote.exists?(base: "CHF")
    provider = FakeProvider.new(single: ->(_from, to, date) { ok(provider_rate(date: date, from: "EUR", to: to, rate: 0.82)) })
    derived = FakeProvider.new(single: ->(from, to, date) { ok(provider_rate(date: date, from: from, to: to, rate: 0.82, observed: false)) })

    assert_equal "invalid", source_with(provider, derived).fetch(base: "CHF", quote: "JOD", on: AS_OF).status
    assert_equal :unavailable, rates.quote("CHF", on: AS_OF).status
    refute ZakatRateQuote.where(base: "CHF", status: "ok").exists?
  end

  test "an unverifiable legacy single can be replaced by an observed prior quote" do
    legacy = ZakatRateQuote.create!(provider: PMA, base: "CHF", quote: "JOD", requested_on: AS_OF,
      quoted_on: AS_OF, rate: "0.99", status: "ok", observed: false, retrieved_at: Time.current)
    provider = FakeProvider.new(single: ->(from, to, date) { ok(provider_rate(date: date - 1, from: from, to: to, rate: 0.82)) })

    assert rates.quote("CHF", on: AS_OF).pending?
    assert_equal [ [ "CHF", AS_OF, "JOD" ] ], rates.tap { |book| book.quote("CHF", on: AS_OF) }.missing
    source_with(provider).fetch(base: "CHF", quote: "JOD", on: AS_OF)
    assert legacy.reload.observed?
    assert_equal :prior, rates.quote("CHF", on: AS_OF).status
    assert_equal AS_OF - 1, legacy.quoted_on
  end

  test "an unsupported pair falls through to the next provider" do
    pma = FakeProvider.new(single: ->(*) { failed(status: 422) })
    blended = FakeProvider.new(single: ->(from, to, date) { ok(provider_rate(date: date, from: from, to: to, rate: 0.048)) })

    record = source_with(pma, blended).fetch(base: "TRY", quote: "JOD", on: AS_OF)

    assert_equal "frankfurter", record.provider
    assert_equal "unsupported", ZakatRateQuote.find_by(provider: PMA, base: "TRY").status
    assert_equal :exact, rates.quote("TRY", on: AS_OF).status
  end

  test "a provider error is recorded, retried later, and never replaces a good quote" do
    seed_quote("USD", on: AS_OF, rate: "0.709")
    erroring = FakeProvider.new(single: ->(*) { failed })

    source_with(erroring).fetch(base: "USD", quote: "JOD", on: AS_OF)
    assert_equal BigDecimal("0.709"), ZakatRateQuote.find_by(provider: PMA, base: "USD").rate

    source_with(erroring).fetch(base: "CHF", quote: "JOD", on: AS_OF)
    failed_row = ZakatRateQuote.find_by(provider: PMA, base: "CHF")
    assert_equal "error", failed_row.status
    refute failed_row.refresh_due?
    assert failed_row.refresh_due?(now: 10.minutes.from_now)
  end

  test "a failed refresh preserves the quote and backs off independently until recovery" do
    quote = seed_quote("USD", on: TODAY, quoted_on: TODAY - 1, rate: "0.709")
    retrieved_at = quote.retrieved_at
    travel 61.minutes

    exact = provider_rate(date: TODAY, from: "USD", to: "JOD", rate: 0.71)
    replies = [ failed, ok(exact) ]
    provider = FakeProvider.new(single: ->(*) { replies.shift })
    source = source_with(provider)

    assert_equal [ [ "USD", TODAY, "JOD" ] ], rates.tap { |book| book.quote("USD", on: TODAY) }.missing
    source.fetch(base: "USD", quote: "JOD", on: TODAY)
    assert_equal [ BigDecimal("0.709"), TODAY - 1, retrieved_at ], quote.reload.attributes.values_at("rate", "quoted_on", "retrieved_at")
    assert quote.refresh_due?
    assert_empty rates.tap { |book| book.quote("USD", on: TODAY) }.missing
    assert_equal quote, source.fetch(base: "USD", quote: "JOD", on: TODAY)
    assert_equal 1, provider.calls.size

    travel 6.minutes
    assert_equal [ [ "USD", TODAY, "JOD" ] ], rates.tap { |book| book.quote("USD", on: TODAY) }.missing
    source.fetch(base: "USD", quote: "JOD", on: TODAY)
    assert_equal [ BigDecimal("0.71"), TODAY, Time.current ], quote.reload.attributes.values_at("rate", "quoted_on", "retrieved_at")
    assert_empty rates.tap { |book| book.quote("USD", on: TODAY) }.missing
    assert_equal 2, provider.calls.size
  end

  test "an empty series can be retried and cannot remove earlier coverage" do
    ZakatAssessment::Rates.unstub(:series_requests)
    start = HAWL_START
    initial = ZakatAssessment::Rates.series_requests([ "XAU" ], from: start, to: AS_OF).sole
    ZakatAssessment::Rates.record_series_result(initial, 1)
    assert ZakatAssessment::Rates.series_requests([ "XAU" ], from: start, to: AS_OF).sole.fetch_due?,
      "legacy markers without observations are eligible for repair"
    seed_series("XAU", rate: "2500", from: start, to: AS_OF)
    extended = ZakatAssessment::Rates.series_requests([ "XAU" ], from: start, to: AS_OF + 1).sole
    ZakatAssessment::Rates.record_series_result(extended, 0)

    assert_equal :ready, ZakatAssessment::Rates.series_requests([ "XAU" ], from: start, to: AS_OF).sole.status
    unavailable = ZakatAssessment::Rates.series_requests([ "XAU" ], from: start, to: AS_OF + 1).sole
    assert_equal :unavailable, unavailable.status
    assert_equal AS_OF, unavailable.covered_through
    refute unavailable.fetch_due?
    assert unavailable.fetch_due?(now: 25.hours.from_now)
  end

  test "a series is stored under each publication date" do
    series = ->(from, to, start_date, _end_date) { ok([ provider_rate(date: start_date, from: from, to: to, rate: 2500.5), provider_rate(date: start_date + 3, from: from, to: to, rate: 2510.25) ]) }
    count = source_with(FakeProvider.new(series: series)).fetch_series(base: "XAU", quote: "JOD", from: Date.new(2026, 11, 1), to: Date.new(2026, 11, 30))

    assert_equal 2, count
    assert_equal [ Date.new(2026, 11, 1), Date.new(2026, 11, 4) ], ZakatRateQuote.where(base: "XAU").order(:quoted_on).pluck(:quoted_on)
    quote = rates.daily_quotes("XAU", from: Date.new(2026, 11, 1), to: Date.new(2026, 11, 6)).fetch(Date.new(2026, 11, 6))
    assert_equal BigDecimal("2510.25"), quote.rate
    assert_equal [ Date.new(2026, 11, 4), PMA, true ], [ quote.quoted_on, quote.provider, quote.series? ]
  end

  test "a series never relabels a single answer's date, so an estimate stays an estimate" do
    saturday = Date.new(2026, 11, 28)
    seed_quote("USD", on: saturday, rate: "0.709", quoted_on: saturday - 2)
    series = ->(from, to, start_date, end_date) { ok((start_date..end_date).map { |day| provider_rate(date: day, from: from, to: to, rate: 0.715) }) }
    source_with(FakeProvider.new(series: series)).fetch_series(base: "USD", quote: "JOD", from: saturday - 3, to: saturday)

    quote = rates.quote("USD", on: saturday)
    daily = rates.daily_quotes("USD", from: saturday - 3, to: saturday)
    assert_equal :prior, quote.status
    assert_equal BigDecimal("0.709"), quote.rate
    assert_equal saturday - 2, quote.quoted_on
    refute quote.series?
    assert_equal quote, daily.fetch(saturday)
  end

  test "a failed series is reported as failed, so it is not marked as fetched" do
    assert_nil source_with(FakeProvider.new(series: ->(*) { failed })).fetch_series(base: "XAU", quote: "JOD", from: AS_OF - 30, to: AS_OF)
    assert_equal 0, source_with(FakeProvider.new(series: ->(*) { ok([]) })).fetch_series(base: "XAU", quote: "JOD", from: AS_OF - 30, to: AS_OF)
  end

  test "a quote too old for the date sends the request on to the next provider" do
    pma = FakeProvider.new(single: ->(from, to, date) { ok(provider_rate(date: date - 8, from: from, to: to, rate: 0.709)) })
    blended = FakeProvider.new(single: ->(from, to, date) { ok(provider_rate(date: date, from: from, to: to, rate: 0.7091)) })

    record = source_with(pma, blended).fetch(base: "USD", quote: "JOD", on: AS_OF)

    assert_equal "frankfurter", record.provider
    quote = rates.quote("USD", on: AS_OF)
    assert_equal :exact, quote.status
    assert_equal BigDecimal("0.7091"), quote.rate
  end

  test "the job asks each missing pair once and refreshes the user's pages" do
    account = zakat_account("Savings", opening: 1_000, currency: "USD")
    assessment = zakat_report({ account => "all_mine" }, debts: false)
    calls = []
    fake = FakeProvider.new(single: ->(from, to, date) { calls << from; ok(provider_rate(date: date, from: from, to: to, rate: from == "XAU" ? 2500 : 0.709)) },
                            series: ->(*) { ok([]) })
    ZakatAssessment::RateSource.stubs(:default).returns(source_with(fake))
    Family.any_instance.expects(:broadcast_refresh).once

    ZakatRatesJob.perform_now(assessment)
    ZakatRatesJob.perform_now(assessment)

    assert_equal %w[USD XAU], calls.sort
  end

  test "an observation stored by Sure while the job is queued refreshes the waiting page" do
    with_test_publication(5_000)
    account = zakat_account("Savings", opening: 10_000, currency: "CHF")
    assessment = zakat_report({ account => "all_mine" }, as_of: AS_OF, debts: false)
    visible = assessment.evaluation(today: TODAY, include_past_years: false)
    assert visible.rates_pending?

    provider = mock
    provider.expects(:fetch_exchange_rate).with(from: "CHF", to: "JOD", date: AS_OF).once
      .returns(ok(provider_rate(date: AS_OF, from: "CHF", to: "JOD", rate: 0.82)))
    ExchangeRate.stubs(:provider).returns(provider)
    ExchangeRate.stubs(:provider_name).returns("frankfurter")
    blank = FakeProvider.new(single: ->(*) { failed(status: 422) })
    source_with(blank).fetch(base: "CHF", quote: "JOD", on: AS_OF)
    ZakatAssessment::RateSource.expects(:default).never
    Family.any_instance.expects(:broadcast_refresh).once

    ExchangeRate.find_or_fetch_rate(from: "CHF", to: "JOD", date: AS_OF)
    ZakatRatesJob.perform_now(assessment, seen: visible.rate_refresh_fingerprint(report_only: true), report_only: true)
  end

  test "the job does not refresh pages after failed or unchanged checks of a usable quote" do
    with_test_publication(5_000)
    account = zakat_account("Savings", opening: 1_000, currency: "USD")
    assessment = zakat_report({ account => "all_mine" }, as_of: TODAY, debts: false)
    seed_quote("USD", on: TODAY, quoted_on: TODAY - 1, rate: "0.709")
    travel 61.minutes

    same = provider_rate(date: TODAY - 1, from: "USD", to: "JOD", rate: 0.709)
    replies = [ failed(status: 404), ok(same) ]
    fake = FakeProvider.new(single: ->(*) { replies.shift })
    ZakatAssessment::RateSource.stubs(:default).returns(source_with(fake))
    Family.any_instance.expects(:broadcast_refresh).never

    ZakatRatesJob.perform_now(assessment)
    ZakatRatesJob.perform_now(assessment)
    assert_equal 1, fake.calls.size
    assert_equal BigDecimal("0.709"), rates.quote("USD", on: TODAY).rate

    travel 25.hours
    ZakatRatesJob.perform_now(assessment)
    assert_equal 2, fake.calls.size
  end
end

require "test_helper"
require Rails.root.join("test/support/zakat_test_helper").to_s

class ExchangeRate::ObservationTest < ActiveSupport::TestCase
  include ZakatTestHelper

  setup do
    setup_zakat_clock
    @provider = mock
    ExchangeRate.stubs(:provider_name).returns("frankfurter")
    ExchangeRate.stubs(:provider).returns(@provider)
    Rails.stubs(:cache).returns(ActiveSupport::Cache::MemoryStore.new)
  end

  test "native single lookup shares a prior observation with Zakat without another provider call" do
    ExchangeRate.expects(:provider).with("frankfurter").once.returns(@provider)
    @provider.expects(:fetch_exchange_rate).with(from: "CHF", to: "JOD", date: AS_OF).once
      .returns(answer(rate("CHF", on: AS_OF - 2, value: "0.82")))

    assert_equal AS_OF - 2, ExchangeRate.find_or_fetch_rate(from: "CHF", to: "JOD", date: AS_OF).date
    row = source.fetch(base: "CHF", quote: "JOD", on: AS_OF)
    refute row.refresh_due?
    assert_equal [ "frankfurter", AS_OF, AS_OF - 2, Time.current ],
      row.attributes.values_at("provider", "requested_on", "quoted_on", "retrieved_at")

    quote = rates.quote("CHF", on: AS_OF)
    assert_equal [ :prior, BigDecimal("0.82"), AS_OF - 2, "frankfurter" ],
      [ quote.status, quote.rate, quote.quoted_on, quote.provider ]
  end

  test "native single lookup reuses Zakat evidence and still populates its reporting table" do
    @provider.expects(:fetch_exchange_rate).with(from: "CHF", to: "JOD", date: AS_OF).once
      .returns(answer(rate("CHF", on: AS_OF, value: "0.82")))
    source.fetch(base: "CHF", quote: "JOD", on: AS_OF)
    refute ExchangeRate.exists?(from_currency: "CHF", to_currency: "JOD", date: AS_OF)

    assert_equal BigDecimal("0.82"), ExchangeRate.find_or_fetch_rate(from: "CHF", to: "JOD", date: AS_OF).rate
    assert_equal BigDecimal("0.82"), ExchangeRate.find_stored_rate(from: "CHF", to: "JOD", date: AS_OF).rate
    assert_equal :exact, rates.quote("CHF", on: AS_OF).status
  end

  test "an older native answer leaves the usable Zakat quote and its next retry intact" do
    @provider.expects(:fetch_exchange_rate).with(from: "CHF", to: "JOD", date: TODAY).twice
      .returns(answer(rate("CHF", on: TODAY - 1, value: "0.82")), answer(rate("CHF", on: TODAY - 2, value: "0.80")))
    original = source.fetch(base: "CHF", quote: "JOD", on: TODAY)
    retrieved_at = original.retrieved_at
    travel 61.minutes

    assert_equal TODAY - 2, ExchangeRate.find_or_fetch_rate(from: "CHF", to: "JOD", date: TODAY).date
    assert_equal [ TODAY - 1, retrieved_at ], original.reload.attributes.values_at("quoted_on", "retrieved_at")
    assert_equal [ [ "CHF", TODAY, "JOD" ] ], rates.tap { |book| book.quote("CHF", on: TODAY) }.missing
  end

  test "native importer and Zakat share a series response without promoting filled or inverse rows" do
    start = AS_OF - 2
    request_start = start - ExchangeRate::Importer::PROVISIONAL_LOOKBACK_DAYS
    window = { from: "CHF", to: "JOD", start_date: request_start, end_date: AS_OF }
    @provider.expects(:fetch_exchange_rates).with(**window).once
      .returns(answer([ rate("CHF", on: start, value: "0.80"), rate("CHF", on: AS_OF, value: "0.82") ]))

    importer(start).import_provider_rates
    assert_equal 2, source.fetch_series(base: "CHF", quote: "JOD", from: request_start, to: AS_OF)
    assert_equal BigDecimal("0.80"), ExchangeRate.find_by!(from_currency: "CHF", to_currency: "JOD", date: start + 1).rate
    assert ExchangeRate.exists?(from_currency: "JOD", to_currency: "CHF", date: start + 1)
    refute ExchangeRate::Observation.for_pair("JOD", "CHF").exists?

    quotes = rates.daily_quotes("CHF", from: start, to: AS_OF)
    assert_equal start, quotes.fetch(start + 1).quoted_on
    assert_equal :prior, quotes.fetch(start + 1).status
    assert quotes.fetch(AS_OF).estimated?
    assert quotes.fetch(AS_OF).series?
  end

  test "native explicit refresh bypasses a series response seeded by Zakat" do
    start = AS_OF - 2
    request_start = start - ExchangeRate::Importer::PROVISIONAL_LOOKBACK_DAYS
    @provider.expects(:fetch_exchange_rates).with(from: "CHF", to: "JOD", start_date: request_start, end_date: AS_OF)
      .twice.returns(answer([ rate("CHF", on: start, value: "0.80") ]), answer([ rate("CHF", on: start, value: "0.85") ]))

    assert_equal 1, source.fetch_series(base: "CHF", quote: "JOD", from: request_start, to: AS_OF)
    importer(start).import_provider_rates
    assert_equal BigDecimal("0.80"), ExchangeRate.find_stored_rate(from: "CHF", to: "JOD", date: AS_OF).rate
    importer(start, clear_cache: true).import_provider_rates
    assert_equal BigDecimal("0.85"), ExchangeRate.find_stored_rate(from: "CHF", to: "JOD", date: AS_OF).rate
  end

  test "native reporting keeps provider-derived values outside the observation store" do
    @provider.expects(:fetch_exchange_rate).with(from: "CHF", to: "JOD", date: AS_OF)
      .returns(answer(rate("CHF", on: AS_OF, value: "0.82", observed: false)))

    assert_equal BigDecimal("0.82"), ExchangeRate.find_or_fetch_rate(from: "CHF", to: "JOD", date: AS_OF).rate
    assert_equal BigDecimal("0.82"), ExchangeRate.find_stored_rate(from: "CHF", to: "JOD", date: AS_OF).rate
    assert rates.quote("CHF", on: AS_OF).pending?
    refute ExchangeRate::Observation.for_pair("CHF", "JOD").exists?
  end

  private
    def source
      ZakatAssessment::RateSource.new(sources: [ ZakatAssessment::RateSource::Source.new(key: "frankfurter", provider: @provider) ])
    end

    def rates
      ZakatAssessment::Rates.new(ZakatAssessment.new, today: TODAY, source_keys: [ "frankfurter" ])
    end

    def rate(from, on:, value:, observed: true)
      Provider::ExchangeRateConcept::Rate.new(date: on, from: from, to: "JOD", rate: BigDecimal(value), observed: observed)
    end

    def answer(data)
      Provider::Response.new(success?: true, data: data, error: nil)
    end

    def importer(start, clear_cache: false)
      ExchangeRate::Importer.new(exchange_rate_provider: @provider, provider_name: "frankfurter", from: "CHF", to: "JOD",
                                 start_date: start, end_date: AS_OF, clear_cache: clear_cache)
    end
end

# Fetches dated quotes for Zakat reports and caches every answer, good or bad,
# in ZakatRateQuote. It never runs while a report renders: the report reads
# the cache, and ZakatRatesJob calls this for whatever is missing.
#
# Sources, in order:
#   1. Sure's Frankfurter provider, narrowed to the Palestine Monetary
#      Authority's own published middle rates ("frankfurter:PMA"). Each quote
#      carries the date PMA published it, so a weekend or a delay is visible.
#      PMA also publishes gold (XAU, one troy ounce) in JOD.
#   2. Sure's configured exchange-rate provider, when PMA does not quote a
#      pair (Frankfurter's blended central-bank rate in a default setup).
#
# Only the currency codes and the date are sent; nothing about the user.
class ZakatAssessment::RateSource
  Source = Data.define(:key, :provider)

  PMA_KEY = "frankfurter:PMA".freeze
  TIMEOUT_SECONDS = 5

  class << self
    def default(family: nil)
      new(sources: default_sources, family: family)
    end

    def default_sources
      sources = [ Source.new(key: PMA_KEY, provider: Provider::Frankfurter.new(timeout: TIMEOUT_SECONDS, max_retries: 1, dataset: "PMA")) ]

      configured = configured_source
      sources << configured if configured && configured.key != PMA_KEY
      sources
    end

    # The order the cache is read in, which is the order sources are asked.
    def source_keys
      default_sources.map(&:key)
    end

    private
      def configured_source
        name = ExchangeRate.provider_name
        provider = if name == "frankfurter"
          Provider::Frankfurter.new(timeout: TIMEOUT_SECONDS, max_retries: 1)
        else
          ExchangeRate.provider(name)
        end
        Source.new(key: name, provider: provider) if provider
      rescue Provider::Registry::Error
        nil
      end
  end

  def initialize(sources:, family: nil, now: -> { Time.current })
    @sources = sources
    @family = family
    @now = now
  end

  # The first usable answer for `base` in `quote` on `on`, trying each source
  # in turn. Every answer is stored, so a failing source is not asked again
  # until its retry time.
  # An answer too old for the date (a publisher pausing over a holiday) does
  # not stop the next source from being asked.
  def fetch(base:, quote:, on:)
    providers = sources.map(&:key)
    retry_keys = providers.index_with { |provider| ZakatRateQuote.retry_provider(provider) }
    cached = ZakatRateQuote.for_pair(base, quote).where(requested_on: on, provider: providers + retry_keys.values).index_by(&:provider)
    answers = sources.map do |source|
      answer = cached[source.key]
      if ZakatRateQuote.fetch_due?(answer, cached[retry_keys.fetch(source.key)], now: @now.call)
        answer = fetch_from(source, base: base, quote: quote, on: on)
      end
      return answer if answer&.ok? && ZakatAssessment::Rates.recent_enough?(answer, on)

      answer
    end
    answers.compact!
    answers.find(&:ok?) || answers.last
  end

  # Every quote between the dates, from the first source that answers. Rows
  # are stored under their own "<source>:series" key, apart from single
  # answers, so a series (which may repeat a rate over days without a
  # publication) can never relabel a single answer's date. Returns the number
  # of usable observations, 0 for an empty result and nil if a transient
  # failure prevented a source from answering and no source supplied rates.
  def fetch_series(base:, quote:, from:, to:)
    transient_failure = false
    sources.each do |source|
      response = source.provider.fetch_exchange_rates(from: base, to: quote, start_date: from, end_date: to)
      unless response.success?
        status = failure_status(response.error)
        capture_failure(source, status, base: base, quote: quote, from: from, to: to)
        transient_failure ||= status == "error"
        next
      end

      received = Array(response.data)
      rates = received.select { |rate| usable_rate?(rate) && rate.date.between?(from, to) }
      capture_failure(source, "invalid", base: base, quote: quote, from: from, to: to) if rates.size < received.size
      next if rates.empty?

      key = ZakatAssessment::Rates.series_provider(source.key)
      return store_series(key, base, quote, rates)
    end
    transient_failure ? nil : 0
  end

  private
    attr_reader :sources

    def fetch_from(source, base:, quote:, on:)
      response = source.provider.fetch_exchange_rate(from: base, to: quote, date: on)

      if response.success?
        rate = response.data
        if usable_rate?(rate) && rate.date <= on
          store(source.key, base, quote, on, status: "ok", quoted_on: rate.date, rate: BigDecimal(rate.rate.to_s))
        else
          # A future-dated or non-positive answer is never used.
          record_failure(source, "invalid", base: base, quote: quote, on: on)
        end
      else
        record_failure(source, failure_status(response.error), base: base, quote: quote, on: on)
      end
    end

    def usable_rate?(rate)
      rate.respond_to?(:rate) && rate.respond_to?(:date) && rate.date.is_a?(Date) && ExchangeRate.valid_rate?(rate.rate)
    end

    def store_series(provider, base, quote, rates)
      observations = rates.index_by(&:date)
      cached = ZakatRateQuote.for_pair(base, quote).where(provider: provider, requested_on: observations.keys).pluck(:requested_on, :rate).to_h
      retrieved_at = @now.call
      rows = observations.sort.filter_map do |date, observation|
        rate = BigDecimal(observation.rate.to_s)
        next if rate == cached[date]

        { provider: provider, base: base, quote: quote, requested_on: date, quoted_on: date, rate: rate, status: "ok", retrieved_at: retrieved_at }
      end
      ZakatRateQuote.upsert_all(rows, unique_by: :index_zakat_rate_quotes_on_lookup) if rows.any?
      observations.size
    end

    # Frankfurter answers 422 for a pair the publisher does not quote and 404
    # for a date outside its data; anything else is a transient failure.
    def failure_status(error)
      status = begin
        JSON.parse(error&.details.to_s)["status"]
      rescue JSON::ParserError, TypeError
        nil
      end

      case status
      when 422 then "unsupported"
      when 404 then "not_found"
      else "error"
      end
    end

    def store(provider, base, quote, requested_on, status:, quoted_on: nil, rate: nil)
      record = ZakatRateQuote.find_or_initialize_by(provider: provider, base: base, quote: quote, requested_on: requested_on)
      record.with_lock(requires_new: true) do
        if record.ok? && (status != "ok" || quoted_on < record.quoted_on)
          retry_key = ZakatRateQuote.retry_provider(provider)
          store(retry_key, base, quote, requested_on, status: status == "ok" ? "not_found" : status)
        else
          record.update!(status: status, quoted_on: quoted_on, rate: rate, retrieved_at: @now.call)
        end
      end
      record
    rescue ActiveRecord::RecordNotUnique
      retry
    end

    def record_failure(source, status, base:, quote:, on:)
      capture_failure(source, status, base: base, quote: quote, on: on)
      store(source.key, base, quote, on, status: status)
    end

    def capture_failure(source, status, **metadata)
      return unless %w[error invalid].include?(status)

      DebugLogEntry.capture(category: "exchange_rates", level: "warn", message: "Zakat rate provider returned #{status}",
                            source: self.class.name, provider_key: source.key, family: @family, metadata: metadata)
    end
end

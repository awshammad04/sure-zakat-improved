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
    def default
      new(sources: default_sources)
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

  def initialize(sources:, now: -> { Time.current })
    @sources = sources
    @now = now
  end

  # The first usable answer for `base` in `quote` on `on`, trying each source
  # in turn. Every answer is stored, so a failing source is not asked again
  # until its retry time.
  # An answer too old for the date (a publisher pausing over a holiday) does
  # not stop the next source from being asked.
  def fetch(base:, quote:, on:)
    answers = sources.map do |source|
      answer = fetch_from(source, base: base, quote: quote, on: on)
      return answer if answer.ok? && ZakatAssessment::Rates.recent_enough?(answer, on)

      answer
    end
    answers.find(&:ok?) || answers.last
  end

  # Every quote between the dates, from the first source that answers. Rows
  # are stored under their own "<source>:series" key, apart from single
  # answers, so a series (which may repeat a rate over days without a
  # publication) can never relabel a single answer's date. Returns the number
  # stored, 0 when the sources answered with nothing, nil when every source failed.
  def fetch_series(base:, quote:, from:, to:)
    answered = false
    sources.each do |source|
      response = source.provider.fetch_exchange_rates(from: base, to: quote, start_date: from, end_date: to)
      next unless response.success?

      answered = true
      rates = Array(response.data).select { |rate| usable_rate?(rate) && rate.date.between?(from, to) }
      next if rates.empty?

      key = ZakatAssessment::Rates.series_provider(source.key)
      rates.each do |rate|
        store(key, base, quote, rate.date, status: "ok", quoted_on: rate.date, rate: BigDecimal(rate.rate.to_s))
      end
      return rates.size
    end
    answered ? 0 : nil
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
          store(source.key, base, quote, on, status: "invalid")
        end
      else
        store(source.key, base, quote, on, status: failure_status(response.error))
      end
    end

    def usable_rate?(rate)
      rate.respond_to?(:rate) && rate.date.is_a?(Date) && ExchangeRate.valid_rate?(rate.rate)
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
      # A transient failure never replaces a good quote already stored.
      return record if record.persisted? && record.ok? && status == "error"

      record.update!(status: status, quoted_on: quoted_on, rate: rate, retrieved_at: @now.call)
      record
    rescue ActiveRecord::RecordNotUnique
      ZakatRateQuote.find_by!(provider: provider, base: base, quote: quote, requested_on: requested_on)
    end
end

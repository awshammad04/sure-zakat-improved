# The dated rates a Zakat report converts with, read from the ZakatRateQuote
# cache (never from a provider while rendering). Every amount is converted
# into JOD with the quote direction "1 unit of the source currency = rate JOD".
#
# A quote is used only when its own date is known and fits the report date:
#   :same     JOD itself, rate 1
#   :exact    dated on the report date
#   :current  the report date is today and the quote is the latest one
#             published, at most MAX_QUOTE_AGE_DAYS old (publishers lag a day
#             or two and skip weekends)
#   :prior    a past report date with no quote of its own, so the latest
#             earlier one within MAX_QUOTE_AGE_DAYS; the result is an estimate
#   :override a dated rate the user entered with its source; an estimate
# and is never used when:
#   :pending      not fetched yet (ZakatRatesJob is on its way)
#   :stale        the newest quote is older than MAX_QUOTE_AGE_DAYS
#   :unsupported  no source quotes the pair
#   :unavailable  the sources failed or answered with an unusable rate
#
# A historical series entry retains its series provenance and is estimated
# even if its date matches the report date. A later quote never stands in for
# an earlier date, and a missing rate is never treated as 1.
class ZakatAssessment::Rates
  TARGET = "JOD".freeze
  GOLD = "XAU".freeze
  # The same window Sure's own conversions accept for a recent rate
  # (ExchangeRate.find_or_fetch_rate).
  MAX_QUOTE_AGE_DAYS = 5
  USABLE = %i[same exact current prior override].freeze
  ESTIMATED = %i[prior override].freeze

  Quote = Data.define(:base, :rate, :status, :requested_on, :quoted_on, :provider, :retrieved_at, :source_title, :source_url, :series) do
    def usable? = ZakatAssessment::Rates::USABLE.include?(status)
    def estimated? = usable? && (series? || ZakatAssessment::Rates::ESTIMATED.include?(status))
    def pending? = status == :pending
    def series? = series
    def convert(amount) = usable? && amount ? amount * rate : nil
  end

  SERIES_MARKER = "series".freeze

  class << self
    # Day-by-day quotes are only complete once a series covering the window
    # has been asked for; a single quote for one day says nothing about the
    # others. The fetch is recorded (in the database, so the web and worker
    # processes agree), and a window ending in the last few days is asked
    # again after 12 hours, when newer publications may exist.
    def mark_series_fetched(base, from, to)
      marker = ZakatRateQuote.find_or_initialize_by(provider: SERIES_MARKER, base: base, quote: TARGET, requested_on: from)
      marker.update!(status: SERIES_MARKER, quoted_on: [ marker.quoted_on, to ].compact.max, rate: nil, retrieved_at: Time.current)
    end

    def series_provider(key)
      "#{key}:series"
    end

    def recent_enough?(row, on)
      row.quoted_on.present? && row.quoted_on <= on && (on - row.quoted_on).to_i <= MAX_QUOTE_AGE_DAYS
    end

    def series_fetched?(base, from, to)
      marker = ZakatRateQuote.find_by(provider: SERIES_MARKER, base: base, quote: TARGET, requested_on: from, status: SERIES_MARKER)
      return false if marker.nil? || marker.quoted_on.nil? || marker.quoted_on < to

      marker.retrieved_at > 12.hours.ago || to < Date.current - MAX_QUOTE_AGE_DAYS
    end
  end

  def initialize(assessment, today:, source_keys: ZakatAssessment::RateSource.source_keys)
    @assessment = assessment
    @today = today
    @source_keys = source_keys
    @series_sources = source_keys.index_by { |key| self.class.series_provider(key) }
    @provider_order = (source_keys + @series_sources.keys).each_with_index.to_h
    @cache = {}
    @direct_quotes = {}
    @requested = Set.new
  end

  def quote(base, on:)
    pair = [ base, on ]
    @requested.add(pair)
    @cache.fetch(pair) { daily_quotes(base, from: on, to: on).fetch(on) }
  end

  # Only explicit report and anniversary requests can enqueue single-date
  # work. The historical scan gets its quotes from the batch and the series job.
  def missing
    @requested.filter_map do |pair|
      quote = @cache.fetch(pair)
      next if %i[same override].include?(quote.status)

      direct = @direct_quotes.fetch(pair)
      pair if quote.pending? || direct.empty? || direct.any?(&:refresh_due?)
    end
  end

  # A single date and a historical window run the same resolver against
  # the same cache rows. A range loads the evidence for all its dates at once.
  def daily_quotes(base, from:, to:)
    if base == TARGET
      return (from..to).index_with { |on| @cache[[ base, on ]] ||= build(base, on, status: :same, rate: BigDecimal("1")) }
    end

    rows = ZakatRateQuote.for_pair(base, TARGET)
      .where(provider: @provider_order.keys, requested_on: (from - MAX_QUOTE_AGE_DAYS)..to).to_a
    direct = rows.reject { |row| @series_sources.key?(row.provider) }.group_by(&:requested_on)
    dated = rows.select { |row| row.quoted_on == row.requested_on && usable_on?(row, row.requested_on) }
      .sort_by { |row| [ row.quoted_on, @provider_order.fetch(row.provider) ] }.uniq(&:quoted_on)

    index = 0
    latest = nil
    (from..to).index_with do |on|
      while index < dated.size && dated[index].quoted_on <= on
        latest = dated[index]
        index += 1
      end
      pair = [ base, on ]
      @direct_quotes[pair] ||= direct.fetch(on, [])
      @cache[pair] ||= resolve(base, on, @direct_quotes.fetch(pair), latest)
    end
  end

  private
    attr_reader :assessment, :today

    def resolve(base, on, direct, latest)
      if base != GOLD && (override = assessment.rate_override_for(base, on))
        return build(base, on, status: :override, rate: override[:rate], quoted_on: override[:on],
                     source_title: override[:source_title], source_url: override[:source_url])
      end

      # A usable answer for this request takes precedence over the series.
      # Some series repeat a price on days when nothing was published.
      answers = direct.select(&:ok?).sort_by { |row| @provider_order.fetch(row.provider) }
      selected = answers.find { |row| usable_on?(row, on) }
      selected ||= latest if latest && self.class.recent_enough?(latest, on)
      selected ||= answers.first
      return classify(selected, base, on) if selected

      if direct.empty? || direct.size < @source_keys.size
        build(base, on, status: :pending)
      elsif direct.all? { |row| row.status == "unsupported" }
        build(base, on, status: :unsupported)
      else
        build(base, on, status: :unavailable)
      end
    end

    def usable_on?(row, on)
      row.ok? && self.class.recent_enough?(row, on) && ExchangeRate.valid_rate?(row.rate)
    end

    def classify(row, base, on)
      status =
        if row.quoted_on.nil? || row.quoted_on > on || !ExchangeRate.valid_rate?(row.rate)
          :unavailable
        elsif row.quoted_on == on
          :exact
        elsif (on - row.quoted_on).to_i > MAX_QUOTE_AGE_DAYS
          :stale
        elsif on == today
          :current
        else
          :prior
        end

      series = @series_sources.key?(row.provider)
      build(base, on, status: status, rate: (row.rate unless status == :unavailable), quoted_on: row.quoted_on,
            provider: @series_sources.fetch(row.provider, row.provider), retrieved_at: row.retrieved_at, series: series)
    end

    def build(base, on, status:, rate: nil, quoted_on: nil, provider: nil, retrieved_at: nil, source_title: nil, source_url: nil, series: false)
      Quote.new(base: base, rate: rate, status: status, requested_on: on, quoted_on: quoted_on, provider: provider,
                retrieved_at: retrieved_at, source_title: source_title, source_url: source_url, series: series)
    end
end

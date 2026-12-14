# Public provider evidence before native reporting fills dates or derives rates.
# The existing cache also holds Zakat's coverage and retry records.
class ExchangeRate::Observation < ApplicationRecord
  self.table_name = "zakat_rate_quotes"

  STATUSES = %w[ok unsupported not_found invalid error series].freeze
  RESPONSE_REUSE_AGE = 5.minutes

  validates :provider, :base, :quote, :requested_on, :retrieved_at, presence: true
  validates :status, inclusion: { in: STATUSES }
  validate :usable_observation, if: :ok?

  scope :for_pair, ->(base, quote) { where(base: base, quote: quote) }

  def ok? = status == "ok"

  def self.retry_provider(provider) = "#{provider}:retry"
  def self.series_provider(provider) = "#{provider}:series"

  def self.observed_rate?(rate, from:, to:)
    rate.is_a?(Provider::ExchangeRateConcept::Rate) && rate.observed && from != to &&
      rate.from == from && rate.to == to && rate.date.is_a?(Date) && ExchangeRate.valid_rate?(rate.rate)
  end

  def self.reusable_single(provider:, from:, to:, on:, lookback:)
    row = for_pair(from, to).find_by(provider: provider, requested_on: on, status: "ok", observed: true)
    return unless row && row.quoted_on&.between?(on - lookback, on) && ExchangeRate.valid_rate?(row.rate)
    return unless row.quoted_on == on || row.retrieved_at >= RESPONSE_REUSE_AGE.ago

    Provider::ExchangeRateConcept::Rate.new(date: row.quoted_on, from: from, to: to, rate: row.rate, observed: true)
  end

  def self.record_single(provider:, from:, to:, on:, rate:, now: Time.current, backoff: false)
    return unless observed_rate?(rate, from: from, to: to) && rate.date <= on

    record(provider, from, to, on, status: "ok", quoted_on: rate.date,
           rate: BigDecimal(rate.rate.to_s), observed: true, now: now, backoff: backoff)
  end

  def self.record(provider, from, to, on, status:, quoted_on: nil, rate: nil, observed: false, now: Time.current, backoff: true)
    row = find_or_initialize_by(provider: provider, base: from, quote: to, requested_on: on)
    row.with_lock(requires_new: true) do
      if row.ok? && row.observed? && (status != "ok" || quoted_on < row.quoted_on)
        if backoff
          record(retry_provider(provider), from, to, on, status: status == "ok" ? "not_found" : status, now: now)
        end
      else
        row.update!(status: status, quoted_on: quoted_on, rate: rate, observed: observed, retrieved_at: now)
      end
    end
    row
  rescue ActiveRecord::RecordNotUnique
    retry
  end

  SeriesFetch = Data.define(:response, :observations)

  # Only replay the actual response to an identical, recent request. A subset
  # of stored observations cannot reconstruct which dates the provider returned.
  def self.fetch_series(provider:, source:, from:, to:, start_date:, end_date:, refresh: false, clock: -> { Time.current })
    key = "exchange_rate:observations:v1:#{provider}:#{from}:#{to}:#{start_date}:#{end_date}"
    if !refresh && (samples = Rails.cache.read(key))
      observations = samples.map do |date, rate|
        Provider::ExchangeRateConcept::Rate.new(date: Date.iso8601(date), from: from, to: to, rate: BigDecimal(rate), observed: true)
      end
      response = Provider::Response.new(success?: true, data: observations, error: nil)
      return SeriesFetch.new(response: response, observations: observations)
    end

    response = source.fetch_exchange_rates(from: from, to: to, start_date: start_date, end_date: end_date)
    received = response.success? ? Array(response.data) : []
    observations = received.select do |rate|
      observed_rate?(rate, from: from, to: to) && rate.date.between?(start_date, end_date)
    end
    if observations.any?
      store_series(series_provider(provider), from, to, observations, now: clock.call)
      if observations.size == received.size
        samples = observations.map { |rate| [ rate.date.iso8601, rate.rate.to_s ] }
        Rails.cache.write(key, samples, expires_in: RESPONSE_REUSE_AGE)
      end
    end
    SeriesFetch.new(response: response, observations: observations)
  end

  def self.store_series(provider, from, to, observations, now:)
    by_date = observations.index_by(&:date)
    cached = for_pair(from, to).where(provider: provider, requested_on: by_date.keys, observed: true)
      .pluck(:requested_on, :rate).to_h
    rows = by_date.sort.filter_map do |date, observation|
      rate = BigDecimal(observation.rate.to_s)
      next if cached[date] == rate

      { provider: provider, base: from, quote: to, requested_on: date, quoted_on: date,
        rate: rate, status: "ok", observed: true, retrieved_at: now }
    end
    upsert_all(rows, unique_by: :index_zakat_rate_quotes_on_lookup) if rows.any?
  end
  private_class_method :store_series

  private
    def usable_observation
      errors.add(:rate, :invalid) unless ExchangeRate.valid_rate?(rate)
      errors.add(:quoted_on, :invalid) if quoted_on.nil? || (requested_on && quoted_on > requested_on)
    end
end

# Fetches the dated quotes a Zakat report is waiting for, then refreshes the
# user's open pages when their rate evidence changes.
#
# Each unique pair and date is asked once per run, with a short timeout, and
# at most MAX_REQUESTS of them, so a report cannot fan out into many calls.
# Only currency codes and dates leave the app.
class ZakatRatesJob < ApplicationJob
  queue_as :high_priority

  MAX_REQUESTS = 12
  LOCK_TTL = 10.minutes

  class << self
    def enqueue(assessment)
      key = lock_key(assessment)
      token = SecureRandom.uuid
      return unless Rails.cache.write(key, token, expires_in: LOCK_TTL, unless_exist: true)

      job = perform_later(assessment, token: token)
    ensure
      release(key, token) if token && !job
    end

    def lock_key(assessment) = "zakat_rates_job:#{assessment.id}"

    def release(key, token)
      Rails.cache.delete(key) if Rails.cache.read(key) == token
    end
  end

  def perform(assessment, token: nil)
    key = self.class.lock_key(assessment)
    unless token && Rails.cache.read(key) == token
      token = SecureRandom.uuid
      return unless Rails.cache.write(key, token, expires_in: LOCK_TTL, unless_exist: true)
    end

    begin
      today = assessment.local_today
      evaluation = assessment.evaluation(today: today)
      before = evaluation.rate_refresh_state
      single_dates = evaluation.missing_quotes.first(MAX_REQUESTS)
      series = evaluation.rate_series_to_fetch
      return if single_dates.empty? && series.empty?

      family = evaluation.assessment.user.family
      source = ZakatAssessment::RateSource.default(family: family)
      target = ZakatAssessment::Rates::TARGET
      single_dates.each do |base, on|
        source.fetch(base: base, quote: target, on: on)
      end
      series.each do |request|
        stored = source.fetch_series(base: request.base, quote: target, from: request.from, to: request.to)
        ZakatAssessment::Rates.record_series_result(request, stored)
      end
      changed = assessment.evaluation(today: today).rate_refresh_state != before
    ensure
      self.class.release(key, token)
    end

    family.broadcast_refresh if changed
  end
end

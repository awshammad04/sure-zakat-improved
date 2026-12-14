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
    def enqueue(assessment, seen: nil, report_only: false)
      key = lock_key(assessment)
      token = SecureRandom.uuid
      return unless Rails.cache.write(key, token, expires_in: LOCK_TTL, unless_exist: true)

      job = perform_later(assessment, token: token, seen: seen, report_only: report_only)
    ensure
      release(key, token) if token && !job
    end

    def lock_key(assessment) = "zakat_rates_job:#{assessment.id}"

    def release(key, token)
      Rails.cache.delete(key) if Rails.cache.read(key) == token
    end
  end

  def perform(assessment, token: nil, seen: nil, report_only: false)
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
      family = evaluation.assessment.user.family
      # A native fetch can fill the quote after enqueue and before this job reads it.
      changed = seen && evaluation.rate_refresh_fingerprint(report_only: report_only) != seen
      if single_dates.any? || series.any?
        fetch_rates(family, single_dates, series)
        changed = assessment.evaluation(today: today).rate_refresh_state != before || changed
      end
    ensure
      self.class.release(key, token)
    end

    family.broadcast_refresh if changed
  end

  private
    def fetch_rates(family, single_dates, series)
      source = ZakatAssessment::RateSource.default(family: family)
      target = ZakatAssessment::Rates::TARGET
      single_dates.each do |base, on|
        source.fetch(base: base, quote: target, on: on)
      end
      series.each do |request|
        stored = source.fetch_series(base: request.base, quote: target, from: request.from, to: request.to)
        ZakatAssessment::Rates.record_series_result(request, stored)
      end
    end
end

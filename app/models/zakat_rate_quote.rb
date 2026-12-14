# Zakat tracks retry and coverage separately from usable public observations.
class ZakatRateQuote < ExchangeRate::Observation
  scope :eligible_singles, -> { where.not(status: "ok").or(where(observed: true)) }

  def self.fetch_due?(answer, failure, now: Time.current)
    (answer.nil? || answer.refresh_due?(now: now)) &&
      (failure.nil? || (answer && failure.retrieved_at < answer.retrieved_at) || failure.refresh_due?(now: now))
  end

  # Whether to ask the provider again. A quote dated on the requested day is
  # final. One from an earlier day is final once the requested day is a few
  # days behind the retrieval, since a later publication can no longer be
  # missing; until then it is re-checked at most hourly. Failures are retried
  # after a few minutes, an unsupported pair after a day.
  def refresh_due?(now: Time.current)
    case status
    when "ok"
      return retrieved_at < now - 1.day unless ZakatAssessment::Rates.recent_enough?(self, requested_on)
      return false if quoted_on == requested_on
      return false if retrieved_at.to_date > requested_on + ZakatAssessment::Rates::MAX_QUOTE_AGE_DAYS

      retrieved_at < now - 1.hour
    when "unsupported", "not_found", "invalid"
      retrieved_at < now - 1.day
    else
      retrieved_at < now - 5.minutes
    end
  end
end

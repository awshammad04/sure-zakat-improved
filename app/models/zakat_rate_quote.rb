# A cached answer from a rate provider for one pair on one requested date:
# "1 base = rate quote", the date the provider's quote is actually from, and
# when it was retrieved. A :retry provider key records a failed refresh
# alongside a usable quote or a historical coverage marker.
#
# Rows hold public market data only, never anything about a user.
class ZakatRateQuote < ApplicationRecord
  # "series" marks the date range covered by a successful series fetch.
  STATUSES = %w[ok unsupported not_found invalid error series].freeze

  validates :provider, :base, :quote, :requested_on, :retrieved_at, presence: true
  validates :status, inclusion: { in: STATUSES }
  validates :rate, presence: true, if: :ok?
  validate :rate_usable, if: :ok?
  validate :quoted_on_not_after_requested_on, if: :ok?

  scope :for_pair, ->(base, quote) { where(base: base, quote: quote) }

  def ok? = status == "ok"

  def self.retry_provider(provider) = "#{provider}:retry"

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

  private
    def rate_usable
      errors.add(:rate, :invalid) unless rate.present? && ExchangeRate.valid_rate?(rate)
    end

    def quoted_on_not_after_requested_on
      errors.add(:quoted_on, :invalid) if quoted_on.nil? || quoted_on > requested_on
    end
end

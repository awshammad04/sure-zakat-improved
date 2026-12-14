# The user's own estimate for a Hawl year the records in Sure don't cover
# (Islamweb fatwa 228949: when the records are incomplete, investigate when
# Nisab was reached and how much was held, and pay what gives a strong
# presumption of discharge). Always shown as an estimate; without a Nisab
# figure for that year it stays open for review.
class ZakatPastYear < ApplicationRecord
  belongs_to :zakat_assessment
  attr_readonly :currency
  before_validation(on: :create) { self.currency ||= zakat_assessment&.calculation_currency }

  validates :hawl_end_on, presence: true, uniqueness: { scope: :zakat_assessment_id }
  validates :wealth, numericality: { greater_than_or_equal_to: 0 }
  validates :debts, numericality: { greater_than_or_equal_to: 0 }
  validates :nisab, numericality: { greater_than: 0 }, allow_nil: true
  validates :basis, presence: true, length: { maximum: 500 }
  validate :hawl_end_on_in_range
  validate :calculation_currency

  def base
    ZakatAssessment::Policy.base_for(wealth, debts)
  end

  # Its calculation state: always an estimate, below Nisab, or open for
  # review while there is no Nisab to compare with.
  def status
    return :needs_review if nisab.nil?

    base >= nisab ? :estimated : :below_nisab
  end

  # Zakat due by this estimate, or nil while there is no Nisab to compare with.
  def due
    return nil if nisab.nil?

    base >= nisab ? ZakatAssessment::Policy.amount_for(base, currency: currency) : ZakatAssessment::Policy::ZERO
  end

  private
    def calculation_currency
      errors.add(:currency, :invalid) if currency != zakat_assessment&.calculation_currency
      %i[wealth debts nisab].each do |field|
        errors.add(field, :invalid) unless ZakatAssessment.valid_amount_precision?(read_attribute_before_type_cast(field), currency)
      end
    end

    def hawl_end_on_in_range
      return if hawl_end_on.nil?

      errors.add(:hawl_end_on, :out_of_range) unless ZakatAssessment::SUPPORTED_DATES.cover?(hawl_end_on)
      limit = zakat_assessment&.as_of_date
      errors.add(:hawl_end_on, :after_report) if limit && hawl_end_on > limit
    end
end

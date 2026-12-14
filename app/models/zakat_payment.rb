# A Zakat payment the user confirms for one Hawl year (the year ending on
# hawl_end_on), in the assessment's calculation currency. Kept apart from what the records say was due, so a
# year shows what was due, what was paid and what remains.
class ZakatPayment < ApplicationRecord
  belongs_to :zakat_assessment
  attr_readonly :currency
  before_validation(on: :create) { self.currency ||= zakat_assessment&.calculation_currency }

  validates :hawl_end_on, :paid_on, presence: true
  validates :amount, numericality: { greater_than: 0 }
  validates :note, length: { maximum: 200 }
  validate :paid_on_not_in_future
  validate :settlement_currency

  private
    def settlement_currency
      errors.add(:currency, :invalid) if currency != zakat_assessment&.calculation_currency
      errors.add(:amount, :invalid) unless ZakatAssessment.valid_amount_precision?(amount_before_type_cast, currency)
    end

    def paid_on_not_in_future
      errors.add(:paid_on, :in_future) if paid_on && paid_on > Date.current
    end
end

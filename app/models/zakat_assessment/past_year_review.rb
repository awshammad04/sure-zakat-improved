# The amount used for a year's payment review. A recorded zero is a
# calculated amount, so the saved estimate only fills a missing amount.
class ZakatAssessment::PastYearReview < Data.define(:end_on, :year, :estimate)
  delegate :due, :status, to: :calculation

  def record? = !year.nil?
  def uses_estimate? = !estimate.nil? && year&.due.nil?

  private
    def calculation = uses_estimate? ? estimate : year
end

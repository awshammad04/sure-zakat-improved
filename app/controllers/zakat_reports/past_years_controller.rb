# Past Hawl years: each completed Hijri year read from the records as of its
# own anniversary, the user's estimates (for a partial year or a year before
# the records), and the payments the user confirmed for each year. One year
# is shown at a time, chosen from the list of all of them (?year=YYYY-MM-DD,
# the year's last day; the newest by default). Only the signed-in user's own
# report.
class ZakatReports::PastYearsController < ApplicationController
  include ZakatReportScoped

  def index
    review = @assessment.past_years_review(today: Date.current)
    @evaluation = review.evaluation
    @assessment = @evaluation.assessment
    @payments = review.payments
    @payment_cutoff = review.payment_cutoff
    @years = review.years
    estimates = review.estimates
    @history_unverified = @evaluation.unverified_history_through?(@evaluation.as_of)
    enqueue_zakat_rates

    record_ends = @years.map(&:end_on)
    year_estimates = estimates.select { |estimate| record_ends.include?(estimate.hawl_end_on) }.index_by(&:hawl_end_on)
    @entries = (@years.map { |year| ZakatAssessment::PastYearReview.new(end_on: year.end_on, year: year, estimate: year_estimates[year.end_on]) } +
                (estimates - year_estimates.values).map { |estimate| ZakatAssessment::PastYearReview.new(end_on: estimate.hawl_end_on, year: nil, estimate: estimate) })
               .sort_by(&:end_on).reverse
    chosen = Date.iso8601(params[:year].to_s) rescue nil
    @selected = @entries.find { |entry| entry.end_on == chosen } || @entries.first

    # Payments for a year the list doesn't show now (its date was corrected
    # past the report date, or the records changed) are still listed.
    @unmatched_payments = @payments.except(*@entries.map(&:end_on)).values.flatten
    @first_record = @evaluation.hawl_series.first&.date
    estimate_for = Date.iso8601(params[:estimate_for].to_s) rescue nil
    @estimate = ZakatPastYear.new(zakat_assessment: @assessment, hawl_end_on: estimate_for)
  end
end

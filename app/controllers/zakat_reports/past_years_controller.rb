# Past Hawl years: each completed Hijri year read from the records as of its
# own anniversary, the user's estimates (for a partial year or a year before
# the records), and the payments the user confirmed for each year. One year
# is shown at a time, chosen from the list of all of them (?year=YYYY-MM-DD,
# the year's last day; the newest by default). Only the signed-in user's own
# report.
class ZakatReports::PastYearsController < ApplicationController
  include ZakatReportScoped

  # One year in the list: read from the records (year), the user's estimate
  # (estimate), or a partial record year with the user's estimate leading.
  Entry = Data.define(:end_on, :year, :estimate) do
    def record? = !year.nil?
    def status = estimate ? estimate.status : year.status
    def due = estimate ? estimate.due : year.due
  end

  def index
    @evaluation = zakat_evaluation
    revision = @assessment.hawl_dates_revision
    estimates = @assessment.with_lock do
      @evaluation = @assessment.evaluation if revision != @assessment.hawl_dates_revision
      @payments = @assessment.payments.order(:paid_on).group_by(&:hawl_end_on)
      @years = @assessment.past_years_for_review(@evaluation, payment_dates: @payments.keys)
      @assessment.past_year_estimates.where(hawl_end_on: ..@evaluation.as_of).order(hawl_end_on: :desc).to_a
    end
    @history_unverified = @evaluation.unverified_history_through?(@evaluation.as_of)
    ZakatRatesJob.perform_later(@assessment) if @evaluation.missing_quotes.any?

    record_ends = @years.map(&:end_on)
    year_estimates = estimates.select { |estimate| record_ends.include?(estimate.hawl_end_on) }.index_by(&:hawl_end_on)
    @entries = (@years.map { |year| Entry.new(end_on: year.end_on, year: year, estimate: year_estimates[year.end_on]) } +
                (estimates - year_estimates.values).map { |estimate| Entry.new(end_on: estimate.hawl_end_on, year: nil, estimate: estimate) })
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

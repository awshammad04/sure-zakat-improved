# The Hawl comes from Sure's dated records (see ZakatAssessment::Evaluation);
# the user only corrects how the Hijri calendar falls locally: a day offset,
# or the completion date of the current Hawl year after a local sighting.
class ZakatReports::HawlsController < ApplicationController
  include ZakatReportScoped

  def edit
    @evaluation = zakat_evaluation
  end

  def update
    @evaluation = zakat_evaluation
    values = params.fetch(:zakat_assessment, {})
    cycle = @evaluation.hawl_info&.cycle
    revision = @assessment.hawl_dates_revision
    saved = @assessment.with_lock(requires_new: true) do
      if revision != @assessment.hawl_dates_revision ||
          (values.key?(:hawl_dates_revision) && values[:hawl_dates_revision] != revision) ||
          (values.key?(:hawl_cycle_key) && values[:hawl_cycle_key] != cycle&.key)
        @assessment.errors.add(:base, :hawl_dates_changed)
        next false
      end

      @assessment.hijri_offset_days = values[:hijri_offset_days] if values.key?(:hijri_offset_days)
      due = zakat_date_param(values, :hawl_due_date)
      if due == :invalid
        @assessment.errors.add(:hawl_due_date, :invalid)
        next false
      end

      due = nil if due&.iso8601 == values[:hawl_due_date_shown]
      @assessment.save_hawl_dates(cycle: cycle, due: due, use_calculated: values[:use_calculated_due_date] == "1")
    end

    if saved
      back_to_report(anchor: "zakat-hawl", notice: t(".saved"))
    else
      if revision != @assessment.hawl_dates_revision
        errors = @assessment.errors
        @evaluation = @assessment.evaluation(today: Date.current, include_past_years: false)
        @assessment = @evaluation.assessment
        @assessment.errors.merge!(errors)
      end
      render :edit, status: :unprocessable_entity
    end
  end
end

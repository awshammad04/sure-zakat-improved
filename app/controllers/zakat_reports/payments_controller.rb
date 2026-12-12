# Recording (or removing) a Zakat payment the user confirms for a Hawl year.
class ZakatReports::PaymentsController < ApplicationController
  include ZakatReportScoped

  def create
    values = params.require(:zakat_payment)
    payment = nil
    saved = @assessment.with_lock do
      payment = @assessment.payments.build(values.permit(:hawl_end_on, :amount, :paid_on, :note))
      if values.key?(:hawl_dates_revision) && values[:hawl_dates_revision] != @assessment.hawl_dates_revision
        payment.errors.add(:base, t("zakat_reports.past_years.dates_changed"))
        next false
      end
      payment.save
    end
    if saved
      redirect_to zakat_report_past_years_path(year: payment.hawl_end_on.iso8601, anchor: "zakat-past-years-browser"), notice: t(".saved")
    else
      redirect_to zakat_report_past_years_path(year: payment.hawl_end_on&.iso8601, anchor: "zakat-past-years-browser"),
                  alert: payment.errors.full_messages.to_sentence
    end
  end

  def destroy
    payment = @assessment.payments.find(params[:id])
    payment.destroy!
    redirect_to zakat_report_past_years_path(year: payment.hawl_end_on.iso8601, anchor: "zakat-past-years-browser"), notice: t(".removed")
  end
end

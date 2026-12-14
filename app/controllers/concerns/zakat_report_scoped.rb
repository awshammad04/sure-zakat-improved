# Every Zakat report request works on the signed-in user's own report and
# nothing else. The first visit starts one (today, eligible accounts included,
# nothing declared); a report saved before per-account choices is converted
# on its next read.
module ZakatReportScoped
  extend ActiveSupport::Concern

  included do
    # The Zakat pages are English only, whatever locale is asked for.
    around_action :use_english
    before_action :require_zakat_enabled
    before_action :set_zakat_assessment
  end

  private
    def use_english(&action)
      I18n.with_locale(:en, &action)
    end

    # Turned off in Settings > Preferences: nothing is read or started.
    def require_zakat_enabled
      return if Current.user.zakat_enabled?

      redirect_to reports_path, alert: t("zakat_reports.disabled")
    end

    def set_zakat_assessment
      @assessment = Current.user.zakat_assessment || ZakatAssessment.start_for!(Current.user)
      @assessment.upgrade_legacy_inputs!
    end

    def zakat_evaluation(&block)
      @evaluation ||= @assessment.evaluation(today: Date.current, include_past_years: false, &block)
      @assessment = @evaluation.assessment
      @evaluation
    end

    def enqueue_zakat_rates
      return unless @evaluation.rate_fetch_needed?

      report_only = @evaluation.past_years.nil?
      ZakatRatesJob.enqueue(@assessment, seen: @evaluation.rate_refresh_fingerprint(report_only: report_only), report_only: report_only)
    end

    # Forms in the drawer submit inside its frame, so a successful save asks
    # Turbo to visit the report; everything else is a plain redirect.
    def back_to_report(anchor: nil, **messages)
      url = zakat_report_path(anchor: anchor)
      respond_to do |format|
        format.turbo_stream do
          # Deliver feedback with this save response. A concurrent refresh
          # must not consume a one-time session flash before the redirect.
          messages.each { |key, message| flash.now[key] = message }
          render turbo_stream: [
            turbo_stream.update("zakat-save-feedback", render_flash_notifications),
            turbo_stream.action(:redirect, url)
          ]
        end
        format.html { redirect_to url, **messages }
      end
    end

    # Gregorian or Hijri date fields under `prefix` (see _date_input), as one
    # canonical Date; nil when blank, :invalid when they do not form a date.
    def zakat_date_param(scope, prefix)
      ZakatAssessment::DateInput.new(scope, prefix: prefix, offset: @assessment.hijri_offset_days).date
    end
end

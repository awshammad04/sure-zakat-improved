# The signed-in user's Zakat report in Reports. It reads Current.user's own
# report and takes no record id, so one member can never reach another's.
class ZakatReportsController < ApplicationController
  include ZakatReportScoped

  before_action :set_breadcrumbs, only: :show

  def show
    zakat_evaluation do |evaluation|
      @unsupported_accounts = ZakatAssessment.unsupported_owned_accounts_for(evaluation.assessment.user).alphabetically.to_a
      @saved_past_years = evaluation.assessment.saved_past_years? if evaluation.no_accounts?
    end
    enqueue_zakat_rates
  end

  # Scoped confirmations: each covers one thing on the report date only, and
  # only what the user was shown (the page sends a fingerprint of it). If an
  # account or debt changed in between, nothing is confirmed.
  def update
    case params[:confirm]
    when "coverage"
      if params[:fingerprint] == @assessment.coverage_fingerprint
        @assessment.confirm_coverage!
        back_to_report(anchor: "zakat-accounts", notice: t(".coverage_confirmed"))
      else
        back_to_report(anchor: "zakat-accounts", alert: t(".changed_since_shown"))
      end
    when "debts"
      fingerprint = zakat_evaluation.debts_fingerprint
      if params[:fingerprint] == fingerprint
        @assessment.confirm_debts!(fingerprint)
        back_to_report(anchor: "zakat-debts", notice: t(".debts_confirmed"))
      else
        back_to_report(anchor: "zakat-debts", alert: t(".changed_since_shown"))
      end
    else
      back_to_report
    end
  end

  private
    def set_breadcrumbs
      @breadcrumbs = [
        [ t("breadcrumbs.home"), root_path ],
        [ t("breadcrumbs.reports"), reports_path ],
        [ t("zakat_reports.title"), nil ]
      ]
    end
end

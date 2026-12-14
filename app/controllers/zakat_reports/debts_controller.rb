# Debts the user adds to their Zakat report for creditors Sure does not
# track. Each is the user's own figure, in its own currency, due on or before
# the report date; it is shown apart from deductions read from Sure.
class ZakatReports::DebtsController < ApplicationController
  include ZakatReportScoped

  before_action :set_debt, only: %i[edit update destroy]

  def new
    @debt = ZakatDebtItem.new(zakat_assessment_id: @assessment.id, kind: "manual", currency: @assessment.calculation_currency,
                              due_on: @assessment.as_of_date, share_percent: 100)
  end

  def create
    @debt = ZakatDebtItem.new(zakat_assessment_id: @assessment.id, kind: "manual")
    @debt.assign_attributes(debt_params)

    if @debt.save
      back_to_report(anchor: "zakat-debts", notice: t(".saved"))
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
  end

  def update
    if @debt.update(debt_params)
      back_to_report(anchor: "zakat-debts", notice: t(".saved"))
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @debt.destroy!
    back_to_report(anchor: "zakat-debts", notice: t(".removed"))
  end

  private
    def set_debt
      @debt = ZakatDebtItem.where(zakat_assessment_id: @assessment.id, kind: "manual").find(params[:id])
    end

    def debt_params
      permitted = params.require(:zakat_debt_item).permit(:name, :amount, :currency, :due_on, :share_percent)
      due_on = zakat_date_param(params[:zakat_debt_item], :due_on)
      permitted[:due_on] = due_on == :invalid ? nil : due_on
      permitted.except(:due_on_calendar)
    end
end

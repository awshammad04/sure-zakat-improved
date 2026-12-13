# The user's decision about a debt Sure reads from one of their liability
# accounts for the report date: keep Sure's figure, leave it out, correct it,
# or (for an account Sure cannot read a due amount from) say what was due.
# Only a line the report currently shows for one of the user's own liability
# accounts can be decided; anything else is a 404.
class ZakatReports::DebtDecisionsController < ApplicationController
  include ZakatReportScoped

  DECISIONS = %w[keep exclude correct].freeze

  before_action :set_line

  def edit
  end

  def update
    decision = params[:decision].to_s
    return head(:unprocessable_entity) unless DECISIONS.include?(decision)

    case decision
    when "keep"
      @item.destroy! if @item.persisted?
      return back_to_report(anchor: "zakat-debts", notice: t(".saved"))
    when "exclude"
      @item.assign_attributes(included: false, amount: nil)
    when "correct"
      @item.assign_attributes(included: true, amount: params.dig(:zakat_debt_item, :amount), share_percent: params.dig(:zakat_debt_item, :share_percent).presence || 100)
      @item.errors.add(:amount, :blank) if @item.amount.blank?
    end

    if @item.errors.none? && @item.save
      back_to_report(anchor: "zakat-debts", notice: t(".saved"))
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private
    def set_line
      account_id = params[:account_id].to_s
      due_on = Date.iso8601(params[:due_on].to_s)
      zakat_evaluation do |evaluation|
        @line = evaluation.debt_lines.find do |line|
          line.kind != :manual && line.account&.id.to_s == account_id && line.due_on == due_on
        end
        raise ActiveRecord::RecordNotFound unless @line && %i[due excluded review].include?(@line.status)

        @item = evaluation.assessment.debt_items.find_or_initialize_by(kind: "record", account_id: @line.account.id, due_on: @line.due_on)
      end
    rescue Date::Error
      raise ActiveRecord::RecordNotFound
    end
end

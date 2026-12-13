# Debts due and unpaid on the report date, from the user's own liability
# accounts in Sure plus the debts the user adds (spec §8.1, rule R03: only a
# debt already due counts, never a whole loan balance).
#
# Credit cards with a statement cycle are read from Sure's statement summary
# as of the date: the closed bill, less payments made after it up to the date.
#   - due on or before the date and not fully paid → a suggested deduction of
#     what was still owed, with the bill's due date;
#   - paid, nothing owed, or not due yet → nothing to deduct (shown as such);
#   - not readable (no cycle, other-currency entries, balances not built, an
#     earlier bill that may still be open) → left for the user to review.
# Loans and other liabilities record what is owed, not what had fallen due,
# so each one with a balance is left for the user to review.
#
# A share grant never brings someone else's debt in: only accounts the user
# owns in Sure are read.
class ZakatAssessment::DebtReader
  Line = Data.define(:key, :kind, :status, :account, :name, :amount, :currency, :share, :due_on, :reason, :item) do
    # kind:   :record (from Sure), :corrected (user's figure for a record),
    #         :resolved (user's figure for a review item), :manual
    # status: :due (counts), :excluded, :paid, :not_due, :review, :pending
    def counts? = status == :due
    def owed = amount && share ? amount * share : nil
  end

  def initialize(assessment, use_loaded_revisions: false)
    @assessment = assessment
    @use_loaded_revisions = use_loaded_revisions
  end

  def lines(as_of: assessment.as_of_date)
    @lines ||= {}
    @lines[as_of] ||= (account_lines(as_of) + manual_lines(as_of))
  end

  def liability_accounts
    @liability_accounts ||= user.finance_accounts
      .included_in_reports
      .historical
      .where(owner_id: user.id, classification: "liability")
      .includes(:accountable)
      .alphabetically
      .to_a
  end

  private
    attr_reader :assessment

    def user = assessment.user

    def record_items
      @record_items ||= assessment.debt_items.select(&:record?).index_by { |item| [ item.account_id, item.due_on ] }
    end

    def account_lines(as_of)
      liability_accounts.filter_map do |account|
        next pending(account, as_of) if uncovered_account_ids.include?(account.id)

        if account.accountable.is_a?(CreditCard)
          card_line(account, as_of)
        else
          liability_review_line(account, as_of)
        end
      end
    end

    # The report date and its anniversaries share the same balance proof.
    def uncovered_account_ids
      @uncovered_account_ids ||= liability_accounts.reject { |account| account.balances_cover_inputs?(use_loaded_revisions: @use_loaded_revisions) }.to_set(&:id)
    end

    def card_line(account, as_of)
      card = account.accountable
      return review(account, as_of, :card_cycle_missing) unless card.statement_cycle_configured? && card.due_day.present?

      summary = card.statement_summary(as_of: as_of, viewer: user)
      return review(account, as_of, :card_unreadable) if summary.nil? || summary.balance.nil? || summary.remaining.nil?

      due_on = summary.last_due_date
      remaining = summary.remaining.amount

      if !remaining.positive?
        info(account, :paid, due_on)
      elsif due_on && due_on <= as_of
        suggestion(account, due_on, remaining)
      else
        # The closed bill is not due yet, but an older bill carried inside it
        # may be, if it was not settled before the date.
        earlier = earlier_bill(card, as_of, summary)
        if earlier.nil?
          review(account, as_of, :card_earlier_bill)
        elsif earlier[:unpaid].positive? && earlier[:due_on] && earlier[:due_on] <= as_of
          suggestion(account, earlier[:due_on], earlier[:unpaid])
        else
          info(account, :not_due, due_on)
        end
      end
    end

    # The bill before the last one: what was left of it at the last close,
    # less the payments made since, which settle the oldest bill first. nil
    # when Sure cannot read that cycle.
    def earlier_bill(card, as_of, summary)
      last_close = card.last_statement_close_date(as_of: as_of)
      earlier = last_close && card.statement_summary(as_of: last_close - 1, viewer: user)
      return nil if earlier.nil? || earlier.remaining.nil? || summary.credits.nil?

      # The earlier cycle's payments run to the day before the last close and
      # the newer cycle's from the day after, so a payment on the close day
      # itself is counted here.
      on_close_day = card.account.entries.excluding_pending.excluding_split_parents
        .where(entryable_type: "Transaction", date: last_close, currency: card.account.currency)
        .where("amount < 0").sum(:amount)
      paid = summary.credits.amount.abs + BigDecimal(on_close_day.to_s).abs

      { unpaid: [ earlier.remaining.amount - paid, 0 ].max, due_on: earlier.last_due_date }
    end

    def liability_review_line(account, as_of)
      balance = account.balances.where(currency: account.currency, date: ..as_of).order(date: :desc).pick(:end_balance)
      return nil if balance.nil? || balance <= 0

      review(account, as_of, :due_part_unknown)
    end

    def suggestion(account, due_on, amount)
      item = record_items[[ account.id, due_on ]]
      return line(account, :record, :excluded, due_on, amount, item: item) if item && !item.included?
      return line(account, :corrected, :due, due_on, item.amount, item: item) if item&.amount.present?

      line(account, :record, :due, due_on, amount, item: item)
    end

    # The user's answer for a review item, recorded for the report date: an
    # amount that was due, or nothing.
    def review(account, as_of, reason)
      item = record_items[[ account.id, as_of ]]
      if item && !item.included?
        line(account, :resolved, :excluded, as_of, BigDecimal("0"), item: item, reason: reason)
      elsif item&.amount.present?
        line(account, :resolved, :due, as_of, item.amount, item: item, reason: reason)
      else
        line(account, :record, :review, as_of, nil, item: item, reason: reason)
      end
    end

    def pending(account, as_of)
      line(account, :record, :pending, as_of, nil, reason: :balances_updating)
    end

    def info(account, status, due_on)
      line(account, :record, status, due_on, nil)
    end

    def line(account, kind, status, due_on, amount, item: nil, reason: nil)
      Line.new(
        key: "account:#{account.id}:#{due_on&.iso8601}", kind: kind, status: status, account: account,
        name: account.name, amount: amount && BigDecimal(amount.to_s), currency: account.currency,
        share: item ? item.share_fraction : BigDecimal("1"), due_on: due_on, reason: reason, item: item
      )
    end

    def manual_lines(as_of)
      assessment.debt_items.select(&:manual?).sort_by(&:created_at).map do |item|
        Line.new(
          key: "manual:#{item.id}", kind: :manual, status: (item.due_on <= as_of ? :due : :not_due),
          account: nil, name: item.name, amount: BigDecimal(item.amount.to_s), currency: item.currency,
          share: item.share_fraction, due_on: item.due_on, reason: nil, item: item
        )
      end
    end
end

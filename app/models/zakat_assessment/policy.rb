# The Zakat on recorded cash calculation and its result states, independent
# of how the figures were read (spec §11–§12). Given amounts already
# in one calculation currency it returns one result; it never reads the database.
#
#   base  = max(cash − eligible debt due, 0)
#   zakat = 2.5% × base, when base ≥ Nisab and the lunar year is complete
#
# Comparisons use the exact, unrounded base; only the Zakat amount is rounded,
# once, to the currency's minor unit.
#
# Precedence (spec §11), first match wins:
#   1. balances or rates still being fetched    → :updating
#   2. anything missing, unknown or behind      → :review_needed
#   3. base below Nisab                         → :below_nisab
#   4. the lunar year still in progress         → :hawl_in_progress
#   5. an estimated threshold or rate, or a Hawl
#      that is unknown, unconfirmed or past     → :estimated
#   6. otherwise                                → :zakat_due
class ZakatAssessment::Policy
  RATE = BigDecimal("0.025")
  ZERO = BigDecimal("0")

  def self.base_for(wealth, debts)
    [ wealth - debts, ZERO ].max if wealth && debts
  end

  def self.amount_for(base, currency:)
    (base * RATE).round(Money::Currency.new(currency).default_precision, BigDecimal::ROUND_HALF_UP)
  end

  Hawl = Data.define(:status, :start_date, :due_date) do
    # status: :complete (completes on the date), :in_progress, :past_due,
    #         :unknown or :needs_confirmation
    def self.unknown = new(status: :unknown, start_date: nil, due_date: nil)
  end

  Input = Data.define(:as_of, :currency, :data_status, :cash_total, :debt_total, :blocking, :conditions, :nisab_amount, :nisab_estimated, :hawl)

  Result = Data.define(
    :as_of, :currency, :verdict, :cash_total, :debt_total, :base,
    :nisab_amount, :nisab_estimated, :comparison, :hawl, :rate,
    :amount, :blocking, :conditions
  ) do
    def amount_shown? = !amount.nil?
    def estimate? = verdict == :estimated
  end

  def initialize(input)
    @input = input
  end

  def result
    return build(:updating) if input.data_status == :updating
    return build(:review_needed) if blocking.any?

    if comparison == :below
      build(:below_nisab)
    elsif hawl.status == :in_progress
      build(:hawl_in_progress)
    elsif conditions.any?
      build(:estimated, amount: self.class.amount_for(base, currency: input.currency))
    else
      build(:zakat_due, amount: self.class.amount_for(base, currency: input.currency))
    end
  end

  private
    attr_reader :input

    def hawl
      input.hawl || Hawl.unknown
    end

    def blocking
      @blocking ||= Array(input.blocking).dup.tap do |list|
        list << :nisab_missing if input.nisab_amount.nil? || !input.nisab_amount.positive?
        list << :cash_unverified if input.cash_total.nil?
        list << :debts_unverified if input.debt_total.nil?
      end.uniq
    end

    # Why a ready result is only an estimate.
    def conditions
      @conditions ||= Array(input.conditions).dup.tap do |list|
        list << :nisab_estimated if input.nisab_estimated
        case hawl.status
        when :unknown then list << :hawl_unknown
        when :needs_confirmation then list << :hawl_needs_confirmation
        when :past_due then list << :hawl_past_due
        end
      end.uniq
    end

    def base
      self.class.base_for(input.cash_total, input.debt_total)
    end

    # :above for a strictly greater base, :at for an equal one (equality
    # meets Nisab), :below, or :unavailable when either side is unknown.
    def comparison
      return :unavailable if base.nil? || input.nisab_amount.nil? || !input.nisab_amount.positive?

      case base <=> input.nisab_amount
      when 1 then :above
      when 0 then :at
      else :below
      end
    end

    def build(verdict, amount: nil)
      ready = !%i[updating review_needed].include?(verdict)
      Result.new(
        as_of: input.as_of,
        currency: input.currency,
        verdict: verdict,
        cash_total: input.cash_total,
        debt_total: input.debt_total,
        base: (base if ready),
        nisab_amount: input.nisab_amount,
        nisab_estimated: input.nisab_estimated,
        comparison: (ready ? comparison : :unavailable),
        hawl: hawl,
        rate: RATE,
        amount: amount,
        blocking: (verdict == :review_needed ? blocking : []),
        conditions: (ready ? conditions : [])
      )
    end
end

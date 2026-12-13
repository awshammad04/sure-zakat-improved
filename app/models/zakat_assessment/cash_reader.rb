# Verifies Sure's materialized balances in the account's own currency.
# Both the report date and the Hawl history use the same checks for an
# established basis, dated activity and usable balance rows. Callers supply
# the assessment and accounts from the same database snapshot.
class ZakatAssessment::CashReader
  ZERO = BigDecimal("0")

  Reading = Data.define(:account, :reason, :balance, :balance_date, :basis_date, :basis_kind) do
    def ok? = reason.nil?
    def carried_forward?(as_of) = ok? && balance_date < as_of
  end

  Snapshot = Data.define(:readings, :asset_readings, :selection_needs_review, :transfer_gap)
  Evidence = Data.define(:bases, :balances, :activity, :foreign_activity)
  Basis = Data.define(:date, :currency, :amount, :kind)
  BalanceRow = Data.define(:date, :end_cash_balance, :end_balance)

  def initialize(assessment)
    @assessment = assessment
  end

  def snapshot(as_of: assessment.as_of_date, assets: [])
    accounts = selected_accounts
    readings = readings_on(accounts + assets, as_of)
    Snapshot.new(
      readings: readings.values_at(*accounts),
      asset_readings: readings.slice(*assets),
      selection_needs_review: accounts.size < assessment.included_account_ids.size,
      transfer_gap: transfer_gap_days(as_of, as_of).include?(as_of)
    )
  end

  # The included accounts the user may still read, in name order.
  def selected_accounts
    @selected_accounts ||= assessment.eligible_accounts
      .where(id: assessment.included_account_ids)
      .includes(:accountable)
      .alphabetically
      .to_a
  end

  # The share drawer may open an account that does not contribute to the
  # report. Its calculation still requires materialized balances to be current.
  def read_on(account, as_of)
    return incomplete(account, :balance_not_current) unless account.balances_cover_inputs?

    readings_on([ account ], as_of).fetch(account)
  end

  # A settled entry before the first trusted basis is evidence of earlier
  # history, even when the balance on that date cannot be verified.
  def first_recorded_dates(accounts)
    balance_entries(Entry.where(account: accounts)).group(:account_id).minimum(:date)
  end

  # The history uses nil for a day that cannot be verified. Before an
  # account's known first record it contributes zero.
  def daily_values(accounts, from, to, first_dates:, stale_accounts:)
    evidence = read_evidence(accounts - stale_accounts, from, to)

    accounts.to_h do |account|
      id = account.id
      first = first_dates[id]
      values = if stale_accounts.include?(account)
        (from..to).index_with { |day| ZERO if first && day < first }
      else
        account_history(account, from, to, first, evidence)
      end
      [ id, values ]
    end
  end

  # On days between the two legs of a confirmed transfer between included
  # accounts, the materialized balances do not establish depletion.
  def transfer_gap_days(from, to)
    ids = selected_accounts.map(&:id)
    return Set.new if ids.size < 2

    Transfer.confirmed
      .joins("JOIN entries inflow_entries ON inflow_entries.entryable_type = 'Transaction' AND inflow_entries.entryable_id = transfers.inflow_transaction_id")
      .joins("JOIN entries outflow_entries ON outflow_entries.entryable_type = 'Transaction' AND outflow_entries.entryable_id = transfers.outflow_transaction_id")
      .where(inflow_entries: { account_id: ids }, outflow_entries: { account_id: ids })
      .where("LEAST(inflow_entries.date, outflow_entries.date) <= :to AND GREATEST(inflow_entries.date, outflow_entries.date) > :from", from: from, to: to)
      .pluck(Arel.sql("LEAST(inflow_entries.date, outflow_entries.date)"), Arel.sql("GREATEST(inflow_entries.date, outflow_entries.date)"))
      .each_with_object(Set.new) do |(start, finish), days|
        days.merge([ start, from ].max...[ finish, to + 1 ].min)
      end
  end

  # Balances behind their latest write, among the included accounts and the
  # liability accounts the debts are read from; and whether that is because
  # a sync is under way, failed, or nothing is coming.
  def freshness(extra_accounts = [])
    stale_accounts = (selected_accounts + extra_accounts).reject { |account| account.balances_cover_inputs?(use_loaded_revisions: true) }
    return [ :ready, [] ] if stale_accounts.empty?

    # Any sync under way for the account (or a family sync that will schedule
    # one, as after a CSV publish) means the write is on its way.
    family_syncing = Sync.where(syncable: assessment.user.family).visible.exists?
    syncing_ids = Sync.for_syncables(stale_accounts).visible.pluck(:syncable_id).to_set
    latest = Sync.latest_by_syncable(stale_accounts)

    statuses = stale_accounts.map do |account|
      sync = latest[[ "Account", account.id ]]
      if family_syncing || syncing_ids.include?(account.id)
        :updating
      elsif sync&.failed? || sync&.stale?
        :failed
      else
        :stale
      end
    end

    [ %i[failed stale updating].find { |status| statuses.include?(status) }, stale_accounts ]
  end

  private
    attr_reader :assessment

    def readings_on(accounts, day)
      evidence = read_evidence(accounts, day, day)
      accounts.index_with do |account|
        id = account.id
        basis = evidence.bases[id]&.last
        rows = evidence.balances[id]
        row = rows&.last
        if asset?(account)
          asset_reading(account, basis, row)
        else
          basis_row = rows&.find { |balance| balance.date == basis&.date }
          reason = cash_balance_reason(account.currency, basis, row, basis_row, evidence.foreign_activity[id]&.last, evidence.activity[id]&.last)
          if reason
            incomplete(account, reason)
          else
            Reading.new(account: account, reason: nil, balance: row.end_cash_balance, balance_date: row.date,
                        basis_date: basis.date, basis_kind: basis.kind)
          end
        end
      end
    end

    def cash_balance_reason(currency, basis, row, basis_row, foreign_on, activity_on)
      return :no_balance_basis if basis.nil?
      return :foreign_currency_activity if basis.currency != currency || (foreign_on && foreign_on >= basis.date)
      return :missing_balance if row.nil? || row.date < basis.date
      return :unproven_basis unless basis_row && basis_row.end_cash_balance == basis.amount
      return :unreflected_activity if activity_on && activity_on > row.date
      return :negative_balance if row.end_cash_balance.negative?

      nil
    end

    def asset_reading(account, valuation, row)
      return incomplete(account, :missing_valuation) if valuation.nil?
      return incomplete(account, :foreign_currency_activity) if valuation.currency != account.currency
      return incomplete(account, :missing_valuation) if row.nil? || row.date < valuation.date
      return incomplete(account, :negative_balance) if row.end_balance.negative?

      Reading.new(account: account, reason: nil, balance: row.end_balance, balance_date: valuation.date,
                  basis_date: valuation.date, basis_kind: valuation.kind)
    end

    def incomplete(account, reason)
      Reading.new(account: account, reason: reason, balance: nil, balance_date: nil, basis_date: nil, basis_kind: nil)
    end

    def valuation_entries(entries)
      entries.where(entryable_type: "Valuation")
    end

    def basis_entries(entries)
      valuation_entries(entries).where(entryable_id: Valuation.where(kind: %w[opening_anchor reconciliation]).select(:id))
    end

    # The entries Sure's balance calculation uses (Balance::SyncCache).
    def balance_entries(entries)
      entries.excluding_pending.excluding_split_parents
    end

    def asset?(account)
      %w[Property Vehicle OtherAsset].include?(account.accountable_type)
    end

    def read_evidence(accounts, from, to)
      cash, assets = accounts.partition { |account| !asset?(account) }
      bases = bases_in_window(cash, assets, from, to)
      balances = balances_in_window(bases, from, to)
      activity, foreign_activity = activity_dates(cash, from, to)
      Evidence.new(bases: bases, balances: balances, activity: activity, foreign_activity: foreign_activity)
    end

    def bases_in_window(cash, assets, from, to)
      cash_bases = basis_entries(Entry.where(account: cash))
      asset_bases = valuation_entries(Entry.where(account: assets))
      bases = cash_bases.or(asset_bases)
      # Earlier valuations cannot affect this window once a later basis exists.
      opening = bases.where(date: ..from).select("DISTINCT ON (entries.account_id) entries.id")
        .order(:account_id, date: :desc, created_at: :desc, id: :desc)
      bases.where(date: (from + 1)..to).or(bases.where(id: opening))
        .joins("JOIN valuations ON valuations.id = entries.entryable_id")
        .order(:date, :created_at, :id)
        .pluck(:account_id, :date, :currency, :amount, "valuations.kind")
        .group_by(&:first).transform_values { |rows| rows.map { |_, *values| Basis.new(*values) } }
    end

    def balances_in_window(bases, from, to)
      balances = Balance.joins(:account).where(account_id: bases.keys).where("balances.currency = accounts.currency")
      prior_balances = balances.where(date: ..from).group(:account_id).maximum(:date)
      prior_basis_dates = bases.values.filter_map { |entries| entries.first.date if entries.first.date <= from }
      prior_dates = prior_balances.values + prior_basis_dates

      balances.where(date: (from + 1)..to).or(balances.where(date: prior_dates)).order(:date)
        .pluck(:account_id, :date, :end_cash_balance, :end_balance).group_by(&:first)
        .transform_values { |rows| rows.map { |_, *values| BalanceRow.new(*values) } }
    end

    def activity_dates(cash, from, to)
      entries = balance_entries(Entry.where(account: cash)).joins(:account)
      activity = {}
      foreign_activity = {}
      entries.where(date: ..from).group(:account_id)
        .pluck(:account_id, Arel.sql("MAX(entries.date)"), Arel.sql("MAX(entries.date) FILTER (WHERE entries.currency <> accounts.currency)"))
        .each do |id, latest, latest_foreign|
          activity[id] = [ latest ]
          foreign_activity[id] = [ latest_foreign ] if latest_foreign
        end

      if from < to
        entries.where(date: (from + 1)..to).group(:account_id, :date).order(:date)
          .pluck(:account_id, :date, Arel.sql("BOOL_OR(entries.currency <> accounts.currency)"))
          .each do |id, date, foreign|
            (activity[id] ||= []) << date
            (foreign_activity[id] ||= []) << date if foreign
          end
      end

      [ activity, foreign_activity ]
    end

    def account_history(account, from, to, first, evidence)
      bases = evidence.bases.fetch(account.id, [])
      rows = evidence.balances.fetch(account.id, [])
      activity = evidence.activity.fetch(account.id, [])
      foreign_activity = evidence.foreign_activity.fetch(account.id, [])
      rows_by_date = rows.index_by(&:date)
      asset = asset?(account)
      currency = account.currency

      (from..to).index_with do |day|
        next ZERO if first && day < first

        basis = last_through(bases, day, &:date)
        row = last_through(rows, day, &:date)
        if asset
          asset_reading(account, basis, row).balance
        else
          reason = cash_balance_reason(currency, basis, row, rows_by_date[basis&.date],
                                       last_through(foreign_activity, day), last_through(activity, day))
          row.end_cash_balance unless reason
        end
      end
    end

    def last_through(records, day, &date)
      index = records.bsearch_index { |record| (date ? date.call(record) : record) > day }
      index ? (records[index - 1] if index.positive?) : records.last
    end
end

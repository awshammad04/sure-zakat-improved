# Verifies Sure's materialized balances in the account's own currency.
# Both the report date and the Hawl history use the same checks for an
# established basis, dated activity and usable balance rows.
class ZakatAssessment::CashReader
  ZERO = BigDecimal("0")

  Reading = Data.define(:account, :reason, :balance, :balance_date, :basis_date, :basis_kind) do
    def ok? = reason.nil?
    def carried_forward?(as_of) = ok? && balance_date < as_of
  end

  Snapshot = Data.define(:readings, :selection_needs_review, :transfer_gap)
  BalanceRow = Data.define(:date, :end_cash_balance, :end_balance)

  def initialize(assessment)
    @assessment = assessment
  end

  def snapshot(as_of: assessment.as_of_date)
    with_consistent_read do
      accounts = selected_accounts
      Snapshot.new(
        readings: accounts.map { |account| read(account, as_of) },
        selection_needs_review: accounts.size < assessment.included_account_ids.size,
        transfer_gap: transfer_gap_days(as_of, as_of).include?(as_of)
      )
    end
  end

  # The included accounts the user may still read, in name order.
  def selected_accounts
    @selected_accounts ||= assessment.eligible_accounts
      .where(id: assessment.included_account_ids)
      .includes(:accountable)
      .alphabetically
      .to_a
  end

  # One cash account's trusted reading on a date, included or not (for the
  # drawer's share calculator).
  def read_on(account, as_of)
    with_consistent_read { read(account, as_of) }
  end

  # A settled entry before the first trusted basis is evidence of earlier
  # history, even when the balance on that date cannot be verified.
  def first_recorded_dates(accounts)
    balance_entries(Entry.where(account: accounts)).group(:account_id).minimum(:date)
  end

  # The history uses nil for a day that cannot be verified. Before an
  # account's known first record it contributes zero.
  def daily_values(accounts, from, to, first_dates:, stale_accounts:)
    current_accounts = accounts - stale_accounts
    cash, assets = current_accounts.partition { |account| !asset?(account) }
    bases = historical_bases(cash, assets, from, to)
    balances = historical_balances(bases, from, to)
    cash_entries = balance_entries(Entry.where(account: cash))
    foreign_entries = cash_entries.joins(:account).where("entries.currency <> accounts.currency")
    activity = activity_dates(cash_entries, from, to)
    foreign_activity = activity_dates(foreign_entries, from, to)

    accounts.to_h do |account|
      id = account.id
      first = first_dates[id]
      values = if stale_accounts.include?(account)
        (from..to).index_with { |day| ZERO if first && day < first }
      else
        account_history(account, from, to, first, bases[id], balances[id], activity[id], foreign_activity[id])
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

  def read_asset(account, as_of)
    valuation = valuation_entries(account.entries).where(date: ..as_of).includes(:entryable).order(date: :desc, created_at: :desc, id: :desc).first
    return incomplete(account, :missing_valuation) if valuation.nil?

    row = account.balances.where(currency: account.currency, date: valuation.date..as_of).order(date: :desc).first
    asset_reading(account, valuation, row)
  end

  # Balances behind their latest write, among the included accounts and the
  # liability accounts the debts are read from; and whether that is because
  # a sync is under way, failed, or nothing is coming.
  def freshness(extra_accounts = [])
    stale_accounts = (selected_accounts + extra_accounts).reject(&:balances_cover_inputs?)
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

    def read(account, as_of)
      basis = basis_entries(account.entries).where(date: ..as_of).includes(:entryable).order(date: :desc, created_at: :desc, id: :desc).first
      return incomplete(account, :no_balance_basis) if basis.nil?

      balances = account.balances.where(currency: account.currency)
      row = balances.where(date: basis.date..as_of).order(date: :desc).first
      basis_row = row&.date == basis.date ? row : balances.find_by(date: basis.date)
      entries = balance_entries(account.entries).where(date: basis.date..as_of)
      foreign_on = entries.where.not(currency: account.currency).maximum(:date)
      activity_on = entries.where(date: (row.date + 1)..as_of).maximum(:date) if row && row.date < as_of
      cash_reading(account, basis, row, basis_row, foreign_on, activity_on)
    end

    def cash_reading(account, basis, row, basis_row, foreign_on, activity_on)
      return incomplete(account, :no_balance_basis) if basis.nil?
      if basis.currency != account.currency || (foreign_on && foreign_on >= basis.date)
        return incomplete(account, :foreign_currency_activity)
      end
      return incomplete(account, :missing_balance) if row.nil? || row.date < basis.date
      return incomplete(account, :unproven_basis) unless basis_row && basis_row.end_cash_balance == basis.amount
      return incomplete(account, :unreflected_activity) if activity_on && activity_on > row.date
      return incomplete(account, :negative_balance) if row.end_cash_balance.negative?

      Reading.new(
        account: account, reason: nil, balance: row.end_cash_balance, balance_date: row.date,
        basis_date: basis.date, basis_kind: basis.entryable.kind
      )
    end

    def asset_reading(account, valuation, row)
      return incomplete(account, :missing_valuation) if valuation.nil?
      return incomplete(account, :foreign_currency_activity) if valuation.currency != account.currency
      return incomplete(account, :missing_valuation) if row.nil? || row.date < valuation.date
      return incomplete(account, :negative_balance) if row.end_balance.negative?

      Reading.new(account: account, reason: nil, balance: row.end_balance, balance_date: valuation.date,
                  basis_date: valuation.date, basis_kind: valuation.entryable.kind)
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

    def historical_bases(cash, assets, from, to)
      cash_bases = basis_entries(Entry.where(account: cash))
      asset_bases = valuation_entries(Entry.where(account: assets))
      cash_bases.or(asset_bases).where(date: ..to).includes(:entryable).order(:date, :created_at, :id)
        .group_by(&:account_id).transform_values do |entries|
          entries.drop(entries.rindex { |entry| entry.date <= from } || 0)
        end
    end

    def historical_balances(bases, from, to)
      balances = Balance.joins(:account).where(account_id: bases.keys).where("balances.currency = accounts.currency")
      prior_balances = balances.where(date: ...from).group(:account_id).maximum(:date)
      prior_basis_dates = bases.values.filter_map { |entries| entries.first.date if entries.first.date < from }
      prior_dates = prior_balances.values + prior_basis_dates

      balances.where(date: from..to).or(balances.where(date: prior_dates)).order(:date)
        .pluck(:account_id, :date, :end_cash_balance, :end_balance).group_by(&:first)
        .transform_values { |rows| rows.map { |_, *values| BalanceRow.new(*values) } }
    end

    def activity_dates(entries, from, to)
      prior = entries.where(date: ...from).group(:account_id).maximum(:date)
      dates = entries.where(date: from..to).distinct.order(:date).pluck(:account_id, :date)
        .group_by(&:first).transform_values { |rows| rows.map(&:last) }
      prior.each { |id, date| (dates[id] ||= []).unshift(date) }
      dates
    end

    def account_history(account, from, to, first, bases, rows, activity, foreign_activity)
      bases ||= []
      rows ||= []
      activity ||= []
      foreign_activity ||= []
      rows_by_date = rows.index_by(&:date)
      asset = asset?(account)

      (from..to).index_with do |day|
        next ZERO if first && day < first

        basis = last_through(bases, day, &:date)
        row = last_through(rows, day, &:date)
        if asset
          asset_reading(account, basis, row).balance
        else
          cash_reading(account, basis, row, rows_by_date[basis&.date],
                       last_through(foreign_activity, day), last_through(activity, day)).balance
        end
      end
    end

    def last_through(records, day, &date)
      index = records.bsearch_index { |record| (date ? date.call(record) : record) > day }
      index ? (records[index - 1] if index.positive?) : records.last
    end

    # Balances, revisions and entries are read in one snapshot, so a sync
    # finishing mid-read cannot mix old and new figures.
    def with_consistent_read(&block)
      if ActiveRecord::Base.connection.transaction_open?
        yield
      else
        ActiveRecord::Base.transaction(isolation: :repeatable_read, &block)
      end
    end
end

# Builds a Zakat report on read, in one consistent database snapshot:
#
#   each included cash account   native balance (CashReader)
#                                × the user's dated share
#                                − unseparated bank interest in that share
#                                × the dated rate to the calculation currency (Rates)
#   each property or vehicle     held for sale only: its dated valuation
#                                × the user's share × the dated rate;
#                                personal, rental and operating assets are
#                                left out (R05, R06)
#   debts due and unpaid         from Sure's records and the user (DebtReader),
#                                × the user's share × the dated rate
#   Nisab                        published figure or a gold-based estimate
#   Hawl                         from Sure's dated records: the day the money
#                                (and stock held for sale) first reached that
#                                day's Nisab after the last day it was all
#                                gone, to one Hijri year later
#
# then hands the totals to Policy. Amounts are summed unrounded; nothing
# here is persisted. A reason is kept with what it is about (an account, an
# asset, a debt, the Nisab...) so the report can show the fix next to it.
class ZakatAssessment::Evaluation
  Reason = Data.define(:key, :subject)
  # Reasons that name an asset whose category rule is not settled here.
  CATEGORY_REVIEWS = %i[livestock_needs_review jewelry_needs_review silver_own_nisab].freeze

  AccountLine = Data.define(:choice, :account, :reading, :share, :owned, :interest, :eligible, :quote, :converted_eligible, :reason) do
    def ok? = reason.nil?
    def native_currency = account.currency
  end

  # counted: held for sale and read; excluded: personal, rental or operating.
  # held is false for gold or silver the records show was not yet held on the
  # report date (it is left out, not counted as zero wealth or reviewed).
  AssetLine = Data.define(:choice, :account, :reading, :purpose, :share, :owned, :quote, :converted_contribution, :reason, :held, :held_from) do
    def initialize(held: true, held_from: nil, **attributes) = super
    def ok? = reason.nil?
    def counted? = ok? && ZakatAccountChoice::COUNTED_PURPOSES.include?(purpose)
    def excluded? = ok? && purpose.present? && !ZakatAccountChoice::COUNTED_PURPOSES.include?(purpose)
    def kind = ZakatAccountChoice.kind_for(account, choice)
    # Excluded by its purpose, but the ruling for it is not settled here:
    # grazing livestock, and jewelry beyond what is customary.
    def needs_review? = excluded? && (purpose == "grazing" || (purpose == "jewelry" && choice.beyond_custom?))
    def native_currency = account.currency

    def reason_subject
      choice&.metal? && quote && reason == :"rate_#{quote.status}" ? quote.base : account
    end
  end

  DebtLine = Data.define(:line, :quote, :converted_owed) do
    delegate :key, :kind, :status, :account, :name, :amount, :currency, :share, :due_on, :reason, :item, :owed, to: :line
  end

  # start: the day the records first show the money at Nisab (this cycle);
  # cycle_start/due: the Hawl year the report date belongs to.
  HawlInfo = Data.define(:cycle, :start_kind) do
    def start = cycle.chain_start
    def cycle_start = cycle.start
    def due = cycle.due
    def calculated_due = cycle.calculated_due
    def corrected = cycle.corrected_due.present?
  end

  # Daily wealth before debts is the evidence used to establish the Hawl.
  # Deductions belong to each report or anniversary calculation, not to a
  # projection of the report date's debts onto earlier days.
  HawlPoint = Data.define(:date, :wealth, :nisab) do
    def below_nisab? = wealth && nisab && wealth.positive? && wealth < nisab
  end

  # How far back the records are read for the Hawl.
  MAX_LOOKBACK_DAYS = 1830
  ZERO = BigDecimal("0")

  attr_reader :assessment, :today, :account_lines, :asset_lines, :debt_lines, :nisab, :hawl, :hawl_info, :result,
              :reasons, :data_status, :stale_accounts, :undecided_accounts, :excluded_accounts, :past_years

  # A completed Hijri Hawl year read from the records, evaluated as of its
  # own anniversary: what was held and owed that day, that day's Nisab and
  # rates, and the Zakat it made due. Zakat stays due for each year that met
  # the conditions (Dar al-Ifta fatwa 889).
  #
  # status is the calculation's own state, apart from any payment:
  #   :due          the base reached a published Nisab, nothing estimated
  #   :estimated    due, based in part on estimated rates or historical inputs
  #   :below_nisab  the base was below that day's Nisab
  #   :needs_review a fact is missing (Nisab, a day's value, a rate, a debt
  #                 to review); due is nil, never zero
  # reasons lists what made it estimated or partial.
  PastYear = Data.define(:start, :end_on, :holdings, :debts, :wealth, :debts_total, :nisab, :nisab_kind,
                         :gold_per_gram, :quotes, :base, :due, :status, :reasons) do
    def amount_known? = %i[due estimated].include?(status)
    def partial? = status == :needs_review

    def self.unverified(end_on:, start: nil)
      new(start: start, end_on: end_on, holdings: [], debts: [], wealth: nil, debts_total: nil, nisab: nil,
          nisab_kind: nil, gold_per_gram: nil, quotes: [], base: nil, due: nil, status: :needs_review, reasons: [ :records_incomplete ])
    end
  end
  Holding = Data.define(:account, :native, :converted, :grams)

  # What leaves a past year's amount unknown: a missing fact, or a category
  # rule this release does not settle.
  PAST_YEAR_BLOCKING = %i[records_incomplete rate_missing debt_review nisab_missing asset_review silver_own_nisab].freeze

  # Every Hawl year completed on or before the report date, newest first,
  # in every chain the records show: a chain starts the first day the money
  # reaches Nisab and ends only on a day it is verifiably all gone, so years
  # completed before a later depletion are kept.
  private def read_past_years
    hawl_chains.flat_map do |start, zero_on|
      hawl_cycles(start, zero_on).filter_map do |cycle|
        next if cycle.due > as_of

        past_year(cycle.start, cycle.due, chain_start: start, opening_unknown: cycle.number == 1 && opening_unknown?(start))
      end
    end.sort_by(&:end_on).reverse
  end

  # Whether the money held just before `start` is unknown (the records begin
  # that day, or the day before cannot be valued) rather than a verified zero.
  def opening_unknown?(start)
    before = hawl_series.find { |point| point.date == start - 1 }
    before.nil? || before.wealth.nil?
  end

  def unverified_history_through?(date)
    return true if @history_unavailable || (hawl_series.empty? && stale_accounts.any?)

    unless defined?(@first_unverified_hawl_day)
      @first_unverified_hawl_day = hawl_series.find { |point| point.wealth.nil? || (point.wealth.positive? && point.nisab.nil?) }&.date
    end
    @first_unverified_hawl_day.present? && @first_unverified_hawl_day <= date
  end

  # [start, first zero day after it (or nil)] for each Hawl chain in the
  # records. A day the records cannot value never starts or ends a chain.
  def hawl_chains
    @hawl_chains ||= read_hawl_chains
  end

  private def read_hawl_chains
    points = hawl_series
    chains = []
    index = 0
    while index < points.size
      point = points[index]
      if point.wealth&.positive? && point.nisab && point.wealth >= point.nisab
        stop = index + 1
        stop += 1 while stop < points.size && !points[stop].wealth&.zero?
        chains << [ point.date, points[stop]&.date ]
        index = stop
      end
      index += 1
    end
    chains
  end

  private def hawl_cycles(start, zero_on)
    @hawl_cycles ||= {}
    @hawl_cycles[[ start, zero_on ]] ||= ZakatAssessment::HawlCycle.for_chain(assessment, start, through: as_of, depleted_on: zero_on)
  end

  # HawlPoints for every day read for the Hawl (empty until they are read).
  def hawl_series
    @hawl_series || []
  end

  def hawl_uses_manual_fx?
    hawl_info.present? && manual_fx_used_to_find_start?(hawl_info.start)
  end

  class << self
    # What the user confirmed about debts: every line that counts, or that
    # was left out, with its figure. A new, removed or changed line asks for
    # the debts confirmation again; nothing else does.
    def debts_fingerprint(lines)
      parts = lines.select { |line| %i[due excluded].include?(line.status) }.map do |line|
        [ line.key, line.status, line.amount&.to_s("F"), line.currency, line.share.to_s("F") ].join("|")
      end
      Digest::SHA256.hexdigest(parts.sort.join("\n"))
    end
  end

  def initialize(assessment, today:, source_keys:, include_past_years:)
    @assessment = assessment
    @today = today
    @rates = ZakatAssessment::Rates.new(assessment, today: today, source_keys: source_keys)
    @nisab_reader = ZakatAssessment::Nisab.new(assessment, rates: rates)
    @metal_fx = []
    @preferred_quotes = {}
    @cash_reader = ZakatAssessment::CashReader.new(assessment)
    @debt_reader = ZakatAssessment::DebtReader.new(assessment, use_loaded_revisions: true)
    @share_fractions = {}
    compute
    load_preferred_quotes([ as_of ]) if result.amount_shown?
    @report_quote_keys = rates.requested_quotes.keys
    if include_past_years
      @past_years = read_past_years
      if preferred_currency
        estimate_dates = assessment.past_year_estimates.where(hawl_end_on: ..as_of).pluck(:hawl_end_on)
        load_preferred_quotes(@past_years.map(&:end_on) + estimate_dates)
      end
    end
  end

  def as_of = assessment.as_of_date
  def currency = assessment.calculation_currency

  def preferred_currency
    return @preferred_currency if defined?(@preferred_currency)

    primary = assessment.preferred_currency
    @preferred_currency = (primary if primary != currency)
  end

  def preferred_quote(on) = @preferred_quotes[on]

  # Pairs and dates ZakatRatesJob should fetch for this report.
  def missing_quotes
    missing = rates.missing
    return missing if @preferred_quotes.empty?

    calculation, equivalents = missing.partition { |base, _, target| base != currency || target != preferred_currency }
    calculation + equivalents
  end

  def rate_series_status
    @rate_series_status || :ready
  end

  def rate_series_to_fetch
    (@rate_series_requests || []).select(&:fetch_due?)
  end

  def rate_fetch_needed?
    missing_quotes.any? || rate_series_to_fetch.any?
  end

  def rates_pending?
    nisab.status == :pending || rate_series_status == :pending ||
      (account_lines + asset_lines).any? { |line| line.reason == :rate_pending } ||
      debt_lines.any? { |line| line.quote&.pending? }
  end

  # A check timestamp alone does not change a calculation or its source.
  def rate_refresh_state(report_only: false)
    quotes = rates.requested_quotes
    quotes = quotes.slice(*@report_quote_keys) if report_only
    [ rate_series_status, hawl_series, quotes.transform_values { |quote| quote.with(retrieved_at: nil) } ]
  end

  def rate_refresh_fingerprint(report_only:)
    Digest::SHA256.hexdigest(rate_refresh_state(report_only: report_only).to_json)
  end

  def known_cash_total
    account_lines.select(&:ok?).sum(BigDecimal("0")) { |line| line.converted_eligible }
  end

  def known_trade_total
    asset_lines.select(&:counted?).sum(BigDecimal("0")) { |line| line.converted_contribution }
  end

  def known_debt_total
    debt_lines.select { |line| line.status == :due && line.converted_owed }.sum(BigDecimal("0"), &:converted_owed)
  end

  def debts_fingerprint
    self.class.debts_fingerprint(debt_lines.map(&:line))
  end

  def debts_confirmed?
    assessment.debts_confirmed?(debts_fingerprint)
  end

  def quotes_used
    @quotes_used ||= distinct_quotes(input_quotes + @metal_fx + nisab.quotes)
  end

  def manual_rate_quotes
    distinct_quotes(input_quotes).reject { |quote| quote.base == ZakatAssessment::Rates::GOLD }
  end

  # Only when the user has no eligible cash account and no property or
  # vehicle at all; accounts that are all left out stay on the page so they
  # can be added back.
  def no_accounts? = @no_accounts

  private
    attr_reader :rates, :cash_reader, :debt_reader

    def input_quotes
      (account_lines + asset_lines + debt_lines).filter_map(&:quote)
    end

    def distinct_quotes(quotes)
      quotes.reject { |quote| quote.status == :same }.uniq
    end

    def load_preferred_quotes(dates)
      target = preferred_currency
      return if target.nil? || dates.empty?

      @preferred_quotes.merge!(rates.quotes_for(currency, dates: dates.uniq.sort, target: target, manual: false))
    end

    def compute
      assets = assessment.eligible_assets.includes(:accountable).alphabetically.to_a
      trade_assets = assets.select { |account| assessment.choice_for(account)&.counted_purpose? }
      valued_assets = trade_assets.select do |account|
        choice = assessment.choice_for(account)
        !choice.metal? && choice.ownership_applies_on?(as_of)
      end
      snapshot = cash_reader.snapshot(assets: valued_assets)
      @data_status, @stale_accounts = cash_reader.freshness(debt_reader.liability_accounts + trade_assets)
      @undecided_accounts = assessment.undecided_accounts.to_a
      @reasons = []

      @account_lines = snapshot.readings.map { |reading| account_line(reading) }
      @asset_lines = assets.map { |account| asset_line(account, snapshot.asset_readings[account]) }
      excluded_ids = assessment.account_choices.reject(&:included?).map(&:account_id)
      excluded = assessment.eligible_accounts.where(id: excluded_ids).index_by(&:id)
      @excluded_accounts = excluded.values_at(*excluded_ids).compact
      @no_accounts = account_lines.empty? && undecided_accounts.empty? && asset_lines.empty? && !assessment.eligible_accounts.exists?
      @debt_lines = debt_reader.lines.map { |line| debt_line(line, on: as_of) }
      @nisab = @nisab_reader.resolve
      @hawl = evaluate_hawl(selection_needs_review: snapshot.selection_needs_review)

      collect_reasons(snapshot)
      @result = ZakatAssessment::Policy.new(policy_input).result
    end

    # --- Cash -------------------------------------------------------------

    def account_line(reading)
      account = reading.account
      choice = assessment.choice_for(account)
      share = share_fraction(choice) if choice.ownership_applies_on?(as_of)

      # A balance behind its latest write is never shown as verified.
      not_current = :balance_not_current if @stale_accounts.include?(account)
      reason = not_current || reading.reason || ownership_reason(choice) || interest_reason(choice)
      owned = reading.balance && share ? reading.balance * share : nil
      interest = share&.positive? ? interest_in(choice) : ZERO

      reason = :interest_exceeds_share if reason.nil? && owned && interest > owned
      eligible = owned - interest if reason.nil? && owned
      quote = rates.quote(account.currency, on: as_of) if share.nil? || share.positive?
      reason ||= rate_reason(quote) if eligible&.positive?

      converted_eligible = if reason.nil? && eligible
        eligible.zero? ? ZERO : quote.convert(eligible)
      end

      AccountLine.new(choice: choice, account: account, reading: reading, share: share, owned: owned,
                      interest: interest, eligible: eligible, quote: quote, converted_eligible: converted_eligible, reason: reason)
    end

    def ownership_reason(choice, on = as_of)
      return :ownership_unanswered if share_fraction(choice).nil?
      return :ownership_not_for_date unless choice.ownership_applies_on?(on)

      nil
    end

    def share_fraction(choice)
      @share_fractions.fetch(choice) { @share_fractions[choice] = choice.share_fraction }
    end

    # Bank interest is not the owner's wealth (S21); it matters only for cash
    # that is the user's.
    def interest_reason(choice)
      return nil unless share_fraction(choice)&.positive?

      if choice.interest_status.nil? || choice.interest_unknown?
        :details_unanswered
      elsif choice.interest_present? && choice.interest_amount.nil?
        :interest_amount_missing
      end
    end

    def rate_reason(quote)
      return nil if quote.nil? || quote.usable?

      quote.pending? ? :rate_pending : :"rate_#{quote.status}"
    end

    # --- Properties and vehicles -----------------------------------------

    def asset_line(account, reading)
      choice = assessment.choice_for(account)
      line = ->(reason:, purpose: nil, share: nil, owned: nil, quote: nil, contribution: nil) do
        AssetLine.new(choice: choice, account: account, reading: reading, purpose: purpose, share: share, owned: owned,
                      quote: quote, converted_contribution: contribution, reason: reason)
      end

      return line.(reason: :purpose_unanswered) if choice&.purpose.nil?
      return line.(reason: :purpose_not_for_date) unless choice.ownership_applies_on?(as_of)
      # Personal use, rental, operating assets, customary jewelry and herds
      # whose ruling is not settled here are not counted.
      return line.(reason: nil, purpose: choice.purpose, contribution: BigDecimal("0")) unless choice.counted_purpose?
      return metal_line(account, choice, line) if choice.metal?

      share = share_fraction(choice)
      reason = (:balance_not_current if @stale_accounts.include?(account)) || reading.reason
      reason ||= :share_unanswered if share.nil?
      owned = reading.balance * share if reason.nil?
      quote = rates.quote(account.currency, on: as_of) if owned&.positive?
      reason ||= rate_reason(quote) if owned&.positive?
      contribution = (owned.zero? ? ZERO : quote.convert(owned)) if reason.nil?

      line.(reason: reason, purpose: choice.purpose, share: share, owned: owned, quote: quote, contribution: contribution)
    end

    # Gold or silver kept as savings or for trade: its pure grams at the
    # dated price per gram (gold from the day's published gold price
    # unless the user gave one; silver from the price the user gave), at the
    # user's share (Fatawa vol. 6, p. 65; Israa 116, p. 55).
    def metal_line(account, choice, line)
      share = share_fraction(choice)
      return line.(reason: :share_unanswered, purpose: choice.purpose) if share.nil?
      return line.(reason: :metal_details_missing, purpose: choice.purpose) if choice.pure_grams.nil?

      # Held from its first valuation in Sure: a report dated before that
      # leaves it out.
      held_from = account.entries.where(entryable_type: "Valuation").minimum(:date)
      if held_from.nil? || held_from > as_of
        return AssetLine.new(choice: choice, account: account, reading: nil, purpose: choice.purpose, share: share, owned: BigDecimal("0"),
                             quote: nil, converted_contribution: BigDecimal("0"), reason: nil, held: false, held_from: held_from)
      end

      # A price the user entered counts only from its own date: a November
      # price is never used for an October report. Gold then takes the day's
      # published price; silver has none and needs a price for this date.
      quote = nil
      price = manual_metal_price(choice, as_of)
      if price.nil? && choice.metal_price_per_gram && !choice.kind_gold?
        return line.(reason: :metal_price_after_date, purpose: choice.purpose, share: share)
      end
      if price
        quote = rates.quote(choice.metal_price_currency, on: as_of)
        reason = rate_reason(quote)
        return line.(reason: reason, purpose: choice.purpose, share: share, quote: quote) if reason

        price = quote.convert(price)
      elsif choice.kind_gold?
        gold = @nisab_reader.gold_price(as_of)
        quote = gold.quote
        @metal_fx.concat(gold.quotes)
        if gold.quotes.any?(&:pending?)
          return line.(reason: :rate_pending, purpose: choice.purpose, share: share, quote: quote)
        end

        price = gold.per_gram
      end
      return line.(reason: :metal_price_missing, purpose: choice.purpose, share: share) if price.nil?

      owned = choice.pure_grams * share
      line.(reason: nil, purpose: choice.purpose, share: share, owned: owned, quote: quote, contribution: owned * price)
    end

    # --- Debts ------------------------------------------------------------

    def debt_line(line, on:)
      owed = line.owed if line.status == :due
      quote = rates.quote(line.currency, on: on) if owed&.positive?
      converted_owed = owed.zero? ? ZERO : quote&.convert(owed) if owed
      DebtLine.new(line: line, quote: quote, converted_owed: converted_owed)
    end

    def debt_total
      debt_total_for(debt_lines)
    end

    def debt_total_for(lines)
      return nil if lines.any? { |line| %i[review pending].include?(line.status) }
      return nil if lines.any? { |line| line.status == :due && line.converted_owed.nil? }

      lines.select { |line| line.status == :due }.sum(ZERO, &:converted_owed)
    end

    # --- Hawl -------------------------------------------------------------

    # Spec §6, taken from Sure's dated records: money counts from the date
    # Sure records it entering an account (an opening balance, or an entry on
    # its own date), so a deposit recorded today for 10 November is in the
    # Hawl from 10 November. The Hawl starts on the first day the user's
    # share of cash and stock held for sale reaches that day's Nisab, after
    # the last day it was all gone; a dip with some money left does not
    # reset it. It completes one Hijri year later, then each Hijri year.
    def evaluate_hawl(selection_needs_review:)
      unknown = ZakatAssessment::Policy::Hawl.unknown
      @history_unavailable = selection_needs_review
      return unknown if selection_needs_review

      contributors = account_lines.to_h { |line| [ line.account, line.choice ] }
      undecided_accounts.each { |account| contributors[account] = nil }
      asset_lines.each do |line|
        choice = line.choice
        contributors[line.account] = choice if choice&.purpose.nil? || choice.counted_purpose? || choice.ownership_effective_on
      end

      accounts = contributors.keys
      first_dates = cash_reader.first_recorded_dates(accounts)
      first_record = first_dates.values.min
      if first_record.nil?
        @history_unavailable = accounts.any?
        return unknown
      end

      from = [ first_record, as_of - MAX_LOOKBACK_DAYS ].max
      return unknown if from > as_of

      currencies = contributors.filter_map do |account, choice|
        next unless choice && (choice.purpose.nil? || choice.counted_purpose?)

        choice.metal? ? choice.metal_price_currency : account.currency
      end
      gold_currency = ZakatAssessment::Nisab::GOLD_CURRENCY
      pairs = currencies.map { |source| [ source, currency ] } +
        [ [ ZakatAssessment::Rates::GOLD, gold_currency ], [ gold_currency, currency ] ]
      @rate_series_requests = rates.series_requests(pairs, from: from, to: as_of)
      statuses = @rate_series_requests.map(&:status)
      @rate_series_status = %i[pending unavailable].find { |status| statuses.include?(status) } || :ready
      if @rate_series_requests.any? { |request| request.covered_through.nil? }
        @history_unavailable = true
        return unknown
      end

      covered_through = [ as_of, *@rate_series_requests.map(&:covered_through) ].min
      values = cash_reader.daily_values(accounts, from, as_of, first_dates: first_dates, stale_accounts: stale_accounts)
      transfer_days = cash_reader.transfer_gap_days(from, as_of)
      @hawl_inputs = { contributors: contributors, values: values, first_dates: first_dates }
      @historical_quotes = Hash.new do |cache, (base, target, manual)|
        cache[[ base, target, manual ]] = rates.daily_quotes(base, from: from, to: as_of, target: target, manual: manual)
      end
      @manual_fx_days = Set.new
      totals = (from..as_of).index_with { |day| total_on(day) if day <= covered_through && !transfer_days.include?(day) }
      historical_lookup = method(:historical_observation)
      @hawl_series = totals.map do |day, total|
        nisab = @nisab_reader.resolve(on: day, &historical_lookup)
        HawlPoint.new(date: day, wealth: total, nisab: nisab.amount)
      end
      # An unverifiable day can hide depletion. A later verified zero
      # establishes a fresh start, independent of gaps in the old cycle.
      last_zero = totals.keys.reverse.find { |day| totals[day]&.zero? }
      return unknown if totals.any? { |day, total| total.nil? && (last_zero.nil? || day > last_zero) }
      start, zero_on = hawl_chains.last
      return unknown unless start && zero_on.nil?

      # A positive day without a Nisab before the apparent crossing could
      # have started this chain earlier than the available records show.
      unknown_crossing = hawl_series.any? do |point|
        point.date < start && (last_zero.nil? || point.date > last_zero) && point.wealth.positive? && point.nisab.nil?
      end
      return unknown if unknown_crossing

      cycles = hawl_cycles(start, nil)
      cycle = cycles.find { |year| year.due == as_of } || cycles.reverse_each.find { |year| year.shown_from <= as_of } || cycles.first
      return unknown unless cycle

      due = cycle.due
      @hawl_info = HawlInfo.new(cycle: cycle, start_kind: (start == first_record ? :first_record : :reached))
      status = if as_of < due then :in_progress
      elsif as_of == due then :complete
      else :past_due
      end
      ZakatAssessment::Policy::Hawl.new(status: status, start_date: cycle.start, due_date: due)
    end

    # The user's share of cash and stock held for sale on `day`; nil
    # when any part of it is not known for that day.
    def total_on(day)
      used_manual_fx = false
      total = @hawl_inputs[:contributors].sum(ZERO) do |account, choice|
        amount = historical_amount(account, choice, day)
        break nil if amount.nil?
        next amount if amount.zero?

        if choice.metal?
          if (price = manual_metal_price(choice, day))
            quote = @historical_quotes[[ choice.metal_price_currency, currency, true ]].fetch(day)
            break nil unless quote.usable?

            used_manual_fx ||= quote.status == :override
            next quote.convert(price) * amount
          end
          price = @nisab_reader.gold_price(day, &method(:historical_observation)).per_gram if choice.kind_gold?
          break nil unless price

          next price * amount
        end

        next amount if account.currency == currency

        quote = @historical_quotes[[ account.currency, currency, true ]].fetch(day)
        break nil unless quote.usable?

        used_manual_fx ||= quote.status == :override
        quote.convert(amount)
      end
      @manual_fx_days.add(day) if total && used_manual_fx
      total
    end

    def manual_fx_used_to_find_start?(start)
      return false if @manual_fx_days.empty?

      # Only days after the last verified zero and through the threshold
      # crossing can establish the start for this chain.
      last_zero = hawl_series.reverse_each.find { |point| point.date < start && point.wealth&.zero? }
      @manual_fx_days.any? { |day| day <= start && (last_zero.nil? || day > last_zero.date) }
    end

    # Verified owned cash or asset value in its native currency, or pure
    # grams for metals. Unanswered details are distinct from a known zero.
    def historical_amount(account, choice, day)
      first = @hawl_inputs[:first_dates][account.id]
      return ZERO if first && day < first
      return nil if choice.nil?

      is_asset = account.accountable_type != "Depository"
      if is_asset
        return nil if choice.purpose.nil?

        applies = choice.ownership_applies_on?(day)
        return (ZERO if applies) unless choice.counted_purpose?
        # Stock only contributes from the date it was held for sale or savings.
        return ZERO unless applies
      end

      value = @hawl_inputs[:values].dig(account.id, day)
      return nil if value.nil? || ownership_reason(choice, day)

      share = share_fraction(choice)
      return choice.pure_grams && choice.pure_grams * share if is_asset && choice.metal?
      return value * share if is_asset
      return nil if interest_reason(choice)

      owned = value * share
      interest = interest_in(choice)
      # An actual zero in the ledger can prove depletion. The current
      # interest amount cannot prove that positive past cash was all interest.
      return owned if day < as_of && owned.zero?
      return nil if interest > owned || (day < as_of && interest.positive? && interest == owned)

      owned - interest
    end

    def interest_in(choice)
      return ZERO unless choice && choice.purpose.blank? && share_fraction(choice)&.positive? && choice.interest_present?

      choice.interest_amount.to_d
    end

    def past_year(start, end_on, chain_start:, opening_unknown: false)
      inputs = @hawl_inputs
      point = hawl_series.find { |each| each.date == end_on }
      reasons = []
      quotes = []
      threshold = @nisab_reader.resolve(on: end_on)
      reasons << :opening_unknown if opening_unknown
      reasons << :records_incomplete if point.nil? || hawl_series.any? { |each| each.date.between?(chain_start, end_on) && each.wealth.nil? }

      holdings = inputs[:contributors].filter_map do |account, choice|
        amount = historical_amount(account, choice, end_on)
        next unless amount&.positive?

        if choice.metal?
          if (price = manual_metal_price(choice, end_on))
            quote = rates.quote(choice.metal_price_currency, on: end_on)
            quotes << quote
            price = quote.convert(price)
          elsif choice.kind_gold?
            gold = @nisab_reader.gold_price(end_on)
            quotes.concat(gold.quotes)
            price = gold.per_gram
          end
          Holding.new(account: account, native: nil, converted: (price * amount if price), grams: amount)
        else
          quote = rates.quote(account.currency, on: end_on)
          quotes << quote
          Holding.new(account: account, native: amount, converted: quote.convert(amount), grams: nil)
        end
      end
      reasons << :rate_missing if holdings.any? { |holding| holding.converted.nil? }
      reasons << :interest_history_unknown if inputs[:contributors].any? { |_account, choice| interest_in(choice).positive? }
      choices = inputs[:contributors]
      silver_grams = holdings.sum(BigDecimal("0")) { |holding| holding.grams && choices[holding.account].kind_silver? ? holding.grams : 0 }
      reasons << :asset_review if asset_lines.any? { |line| line.needs_review? && line.account.start_date < end_on }

      # Debts as Sure reads them on the anniversary itself, at that day's rate.
      historical_debts = debt_reader.lines(as_of: end_on).map { |line| debt_line(line, on: end_on) }
      debts = historical_debts.filter_map do |debt|
        line = debt.line
        reasons << :debt_review if %i[review pending].include?(line.status)
        next unless line.status == :due && line.owed&.positive?

        quotes << debt.quote
        reasons << :rate_missing if debt.converted_owed.nil?
        debt
      end
      debts_total = debt_total_for(historical_debts)

      wealth = point&.wealth
      nisab = threshold.amount
      reasons << :nisab_missing if nisab.nil?
      base = ZakatAssessment::Policy.base_for(wealth, debts_total)
      kind = threshold.kind
      reasons << :gold_nisab if kind == :gold_estimate && nisab
      quotes = distinct_quotes(quotes + threshold.quotes)
      reasons << :rate_estimated if quotes.any?(&:estimated?)
      reasons << :hawl_manual_fx if manual_fx_used_to_find_start?(chain_start)
      reasons << :silver_own_nisab if silver_grams >= SILVER_NISAB_GRAMS && base && nisab && base < nisab

      status = if base.nil? || (reasons & PAST_YEAR_BLOCKING).any? then :needs_review
      elsif base < nisab then :below_nisab
      elsif (reasons & %i[gold_nisab opening_unknown interest_history_unknown rate_estimated hawl_manual_fx]).any? then :estimated
      else :due
      end
      due = case status
      when :due, :estimated then ZakatAssessment::Policy.amount_for(base, currency: currency)
      when :below_nisab then BigDecimal("0")
      end
      PastYear.new(start: start, end_on: end_on, holdings: holdings, debts: debts, wealth: wealth, debts_total: debts_total,
                   nisab: nisab, nisab_kind: kind, gold_per_gram: threshold.gold_price_per_gram,
                   quotes: quotes, base: base, due: due, status: status, reasons: reasons.uniq)
    end

    def historical_observation(base, target, day)
      @historical_quotes[[ base, target, false ]].fetch(day)
    end

    # The price per gram the user entered, if it is valid on `day`: dated on
    # or before it (an undated price from before dated prices were asked for
    # stands for every day).
    def manual_metal_price(choice, day)
      price = choice.metal_price_per_gram
      price if price && (choice.metal_price_on.nil? || choice.metal_price_on <= day)
    end

    # --- Reasons ----------------------------------------------------------

    def collect_reasons(snapshot)
      counted_assets = asset_lines.count(&:counted?)
      add(:no_accounts, :accounts) if account_lines.empty? && counted_assets.zero? && !snapshot.selection_needs_review
      add(:selection_needs_review, :accounts) if snapshot.selection_needs_review
      add(:new_accounts, :accounts) if undecided_accounts.any?
      add(:transfer_gap, :accounts) if snapshot.transfer_gap

      account_lines.reject(&:ok?).each do |line|
        add(line.reason, line.account) unless %i[rate_pending balance_not_current].include?(line.reason)
      end
      asset_lines.reject(&:ok?).each do |line|
        add(line.reason, line.reason_subject) unless %i[rate_pending balance_not_current].include?(line.reason)
      end
      # A category rule this release does not settle comes before any
      # verdict, named on its asset: a grazing herd, jewelry beyond what is
      # customary, and silver that reaches its own Nisab while the total is
      # below the gold-based one.
      asset_lines.select(&:needs_review?).each do |line|
        add(line.purpose == "grazing" ? :livestock_needs_review : :jewelry_needs_review, line.account)
      end
      silver_review_lines.each { |line| add(:silver_own_nisab, line.account) }

      add(:coverage_unconfirmed, :coverage) unless assessment.coverage_confirmed?

      debt_lines.select { |line| line.status == :review }.each { |line| add(:debt_review, line) }
      debt_lines.select { |line| line.status == :due && line.converted_owed.nil? && line.quote && !line.quote.pending? }.each do |line|
        add(:"rate_#{line.quote.status}", line)
      end
      unless debts_confirmed?
        changed = assessment.debts_confirmed_on == as_of && assessment.debts_confirmed_fingerprint.present?
        add(changed ? :debts_changed : :debts_unconfirmed, :debts)
      end

      add(:nisab_missing, :nisab) if nisab.status == :missing
      add(:balances_behind, :balances) if %i[stale failed].include?(data_status)
    end

    def add(key, subject)
      @reasons << Reason.new(key: key, subject: subject)
    end

    def conditions
      list = []
      list << :rate_estimated if quotes_used.any?(&:estimated?)
      list << :hawl_manual_fx if hawl_uses_manual_fx?
      # Stock that became held for sale after this Hawl year began has not
      # been held for sale for the whole year.
      if hawl_info && asset_lines.any? { |line| line.counted? && line.choice.ownership_effective_on && line.choice.ownership_effective_on > hawl_info.cycle_start }
        list << :asset_hawl_unconfirmed
      end
      list << :metal_price_entered if asset_lines.any? { |line| line.counted? && line.held && line.choice.metal? && manual_metal_price(line.choice, as_of) }
      list << :interest_history_unknown if hawl_info && account_lines.any? { |line| line.ok? && interest_in(line.choice).positive? }
      list
    end

    # Silver is counted with the money against the gold-based Nisab; when the
    # silver alone weighs 595 g pure or more but the total stays below that
    # Nisab, which Nisab applies (Israa 116, p. 55) needs review.
    SILVER_NISAB_GRAMS = BigDecimal("595")

    def silver_review_lines
      lines = asset_lines.select { |line| line.counted? && line.choice.kind_silver? }
      silver = lines.sum(BigDecimal("0")) { |line| line.owned || 0 }
      return [] if silver < SILVER_NISAB_GRAMS || nisab.amount.nil?

      (known_cash_total + known_trade_total - known_debt_total) < nisab.amount ? lines : []
    end

    def overall_status
      return :updating if data_status == :updating || rates_pending? || debt_lines.any? { |line| line.status == :pending }

      :ready
    end

    def policy_input
      ready_lines = account_lines.all?(&:ok?) && asset_lines.all?(&:ok?)
      total = known_cash_total + known_trade_total if ready_lines && (account_lines.any? || asset_lines.any?(&:counted?))

      ZakatAssessment::Policy::Input.new(
        as_of: as_of,
        currency: currency,
        data_status: overall_status,
        cash_total: total,
        debt_total: debt_total,
        blocking: reasons.map(&:key),
        conditions: conditions,
        nisab_amount: nisab.amount,
        nisab_estimated: nisab.estimated?,
        hawl: hawl
      )
    end
end

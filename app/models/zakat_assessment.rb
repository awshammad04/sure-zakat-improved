# A user's Zakat on recorded cash report (method PS-CASH-V2; see docs/zakat/).
#
# The record holds only what the user decided or stated: the report date,
# which accounts are in it and how much of each is theirs
# (ZakatAccountChoice), their decisions about debts (ZakatDebtItem), dated
# confirmations, the Hawl dates and any sourced exchange rate they
# entered. Balances, rates, the Nisab, debts from Sure and amounts are derived
# on read. Previously listed Hawl boundaries keep years identifiable while
# their calculation cannot be verified.
#
# Every figure is reported in JOD.
class ZakatAssessment < ApplicationRecord
  METHODOLOGY_VERSION = "PS-CASH-V2".freeze
  LEGACY_METHODOLOGY_VERSION = "PS-CASH-V1".freeze
  INPUTS_VERSION = 2
  REPORT_CURRENCY = "JOD".freeze
  # Dates the report can show in both calendars (Hijri 1317–1528 AH); a
  # mistyped year is rejected instead of breaking every page.
  SUPPORTED_DATES = Date.new(1900, 1, 1)..Date.new(2100, 12, 31)
  DATE_ATTRIBUTES = %i[as_of_date hawl_start_date hawl_due_date hawl_restart_date hawl_restart_due_date].freeze

  belongs_to :user
  has_many :account_choices, class_name: "ZakatAccountChoice", dependent: :delete_all
  has_many :debt_items, class_name: "ZakatDebtItem", dependent: :delete_all
  has_many :payments, class_name: "ZakatPayment", dependent: :delete_all
  has_many :past_year_estimates, class_name: "ZakatPastYear", dependent: :delete_all

  enum :hawl_depletion_status, { not_depleted: "not_depleted", depleted: "depleted", unknown: "unknown" }, prefix: :hawl, validate: { allow_nil: true }

  before_validation :clear_inapplicable_inputs
  # V2 reports are in JOD. A record saved under V1 keeps its own currency here,
  # which is what its legacy debt was entered in.
  before_validation { self.currency ||= REPORT_CURRENCY }

  validates :as_of_date, presence: true
  validates :methodology_version, inclusion: { in: [ METHODOLOGY_VERSION, LEGACY_METHODOLOGY_VERSION ] }
  validates :hijri_offset_days, inclusion: { in: -2..2 }
  validate :as_of_date_not_in_future
  validate :dates_in_supported_range
  validate :hawl_dates_in_order
  validate :rate_overrides_well_formed

  class << self
    # The accounts the method can read for `user`: the user's finance accounts
    # that are included in reports (closed ones too, for historical dates),
    # owned by the user in Sure, manual, and cash of any kind (cash, checking,
    # savings, deposits; any subtype or none), in any currency. A share grant
    # alone is never enough.
    def eligible_accounts_for(user)
      user.finance_accounts
        .included_in_reports
        .historical
        .manual
        .where(owner_id: user.id, accountable_type: "Depository")
    end

    # The user's own properties and vehicles, in any currency. Each is read
    # only for what the user says it is held for; only stock held for sale
    # (trade) counts.
    def eligible_assets_for(user)
      user.finance_accounts
        .included_in_reports
        .historical
        .where(owner_id: user.id, accountable_type: %w[Property Vehicle OtherAsset])
    end

    # The user's own accounts that hold wealth this method cannot read (linked
    # accounts, investments, crypto and other assets). Shown as a coverage
    # hint only.
    def unsupported_owned_accounts_for(user)
      user.finance_accounts
        .included_in_reports
        .visible
        .where(owner_id: user.id, classification: "asset")
        .where.not(id: eligible_accounts_for(user).select(:id))
        .where.not(id: eligible_assets_for(user).select(:id))
    end

    # The first report: today, every eligible account included and nothing
    # declared. Including an account is not a statement about it.
    def start_for!(user)
      transaction do
        assessment = user.create_zakat_assessment!(as_of_date: local_today_for(user))
        eligible_accounts_for(user).visible.pluck(:id).each do |account_id|
          assessment.account_choices.create!(account_id: account_id, included: true)
        end
        assessment
      end
    rescue ActiveRecord::RecordNotUnique
      user.reload.zakat_assessment
    end

    def local_today_for(user)
      zone = user.family&.resolved_time_zone || Time.zone
      Time.current.in_time_zone(zone).to_date
    end
  end

  def eligible_accounts
    self.class.eligible_accounts_for(user)
  end

  def eligible_assets
    self.class.eligible_assets_for(user)
  end

  def local_today
    self.class.local_today_for(user)
  end

  def included_account_ids
    account_choices.select(&:included?).map(&:account_id)
  end

  def choice_for(account)
    account_choices.find { |choice| choice.account_id == account.id }
  end

  # Eligible accounts the user has not yet included or left out. They are
  # shown as new and never added silently.
  def undecided_accounts
    decided = account_choices.map(&:account_id)
    eligible_accounts.visible.where.not(id: decided).alphabetically
  end

  # What a coverage confirmation covers: the accounts included when it was
  # shown, so one added in between is not confirmed without being seen.
  def coverage_fingerprint
    Digest::SHA256.hexdigest(included_account_ids.map(&:to_s).sort.join(","))
  end

  def coverage_confirmed?
    coverage_confirmed_on == as_of_date && Array(coverage_confirmed_account_ids).map(&:to_s).sort == included_account_ids.map(&:to_s).sort
  end

  def confirm_coverage!
    update!(coverage_confirmed_on: as_of_date, coverage_confirmed_account_ids: included_account_ids)
  end

  def debts_confirmed?(fingerprint)
    debts_confirmed_on == as_of_date && debts_confirmed_fingerprint == fingerprint
  end

  def confirm_debts!(fingerprint)
    update!(debts_confirmed_on: as_of_date, debts_confirmed_fingerprint: fingerprint)
  end

  # A rate the user entered for `currency`, when its date serves `on`.
  def rate_override_for(currency, on)
    entry = (rate_overrides || {})[currency]
    return nil if entry.blank?

    rate_on = Date.iso8601(entry["on"].to_s)
    return nil unless rate_on.between?(on - ZakatAssessment::Rates::MAX_QUOTE_AGE_DAYS, on)

    { rate: BigDecimal(entry["rate"].to_s), on: rate_on, source_title: entry["source_title"], source_url: entry["source_url"] }
  rescue ArgumentError, TypeError, Date::Error
    nil
  end

  def set_rate_override(currency, rate:, on:, source_title:, source_url: nil)
    overrides = (rate_overrides || {}).dup
    overrides[currency] = { "rate" => rate.to_s, "on" => on.to_s, "source_title" => source_title.to_s.strip, "source_url" => source_url.to_s.strip.presence }
    self.rate_overrides = overrides
  end

  def clear_rate_override(currency)
    self.rate_overrides = (rate_overrides || {}).except(currency)
  end

  def hijri(date)
    ZakatAssessment::Hijri.from_date(date, offset: hijri_offset_days)
  end

  # The Hijri anniversary `years` after `start`, in the report's calendar.
  def hijri_anniversary(start, years = 1)
    return nil unless SUPPORTED_DATES.cover?(start)

    hijri(start).anniversary(years).to_date(offset: hijri_offset_days)
  end

  # The completion date the user corrected for local moon sighting. It is
  # kept with the Hawl year it was given for (hawl_start_date) and applies
  # only while the records still put that year's start on the same day.
  def corrected_hawl_due_date(cycle_start)
    hawl_due_date if hawl_due_date.present? && hawl_start_date == cycle_start
  end

  # A Hawl year's payments (and the user's estimate for it) follow the year
  # when its completion date is corrected, or the correction is removed.
  def move_year!(from, to)
    return if from.nil? || to.nil? || from == to

    with_lock do
      payments.where(hawl_end_on: from).update_all(hawl_end_on: to, updated_at: Time.current)
      unless past_year_estimates.exists?(hawl_end_on: to)
        past_year_estimates.where(hawl_end_on: from).update_all(hawl_end_on: to, updated_at: Time.current)
      end
      dates = known_hawl_year_dates.dup
      if (start = dates.delete(from.iso8601))
        dates[to.iso8601] = start
        update_columns(known_hawl_year_dates: dates)
      end
    end
  end

  def past_years_for_review(evaluation, payment_dates:)
    years = evaluation.past_years
    remembered = remember_hawl_year_dates(evaluation, years)
    pending_dates = payment_dates.index_with(nil).merge(remembered)
    pending_dates.select! do |end_on, _|
      end_on.between?(evaluation.as_of - ZakatAssessment::Evaluation::MAX_LOOKBACK_DAYS, evaluation.as_of) &&
        evaluation.unverified_history_through?(end_on) && years.none? { |year| year.end_on == end_on }
    end

    # A gap at the opening can suggest a later start. Keep the known year
    # in its place until there is enough evidence to replace it.
    years = years.reject do |year|
      year.reasons.include?(:opening_unknown) &&
        pending_dates.any? { |end_on, start| start && year.start < end_on && start < year.end_on }
    end
    years + pending_dates.map do |end_on, start|
      ZakatAssessment::Evaluation::PastYear.unverified(end_on: end_on, start: start)
    end
  end

  def evaluation(today: local_today)
    ZakatAssessment::Evaluation.new(self, today: today)
  end

  # Converts a record saved before per-account choices, debts in their own
  # currency (inputs_version 1). Nothing it said is widened: answers carry
  # over only for the date and accounts they were given for, a debt keeps its
  # own currency, a typed threshold is not carried over, and the legacy
  # columns stay as they were.
  def upgrade_legacy_inputs!
    return if inputs_version >= INPUTS_VERSION

    transaction do
      ZakatAssessment::LegacyUpgrade.new(self).apply
      self.inputs_version = INPUTS_VERSION
      self.methodology_version = METHODOLOGY_VERSION
      save!(validate: false)
    end
  end

  private
    def remember_hawl_year_dates(evaluation, years)
      to = evaluation.as_of
      from = to - ZakatAssessment::Evaluation::MAX_LOOKBACK_DAYS
      # Store dates only. A current calculation supplies every amount.
      verified = years.reject do |year|
        year.reasons.include?(:records_incomplete) ||
          (year.reasons.include?(:opening_unknown) && evaluation.unverified_history_through?(year.start))
      end.to_h { |year| [ year.end_on.iso8601, year.start.iso8601 ] }

      with_lock do
        dates = known_hawl_year_dates.select do |key, _|
          end_on = Date.iso8601(key)
          end_on >= from && (end_on > to || evaluation.unverified_history_through?(end_on))
        end.merge(verified)
        update_columns(known_hawl_year_dates: dates) if dates != known_hawl_year_dates
        dates.to_h { |key, value| [ Date.iso8601(key), Date.iso8601(value) ] }
      end
    end

    def clear_inapplicable_inputs
      unless hawl_depleted?
        self.hawl_restart_date = nil
        self.hawl_restart_due_date = nil
      end
    end

    def dates_in_supported_range
      DATE_ATTRIBUTES.each do |attribute|
        value = public_send(attribute)
        errors.add(attribute, :out_of_range) if value && !SUPPORTED_DATES.cover?(value)
      end
    end

    def as_of_date_not_in_future
      return if as_of_date.blank?

      errors.add(:as_of_date, :in_future) if as_of_date > local_today
    end

    def hawl_dates_in_order
      if hawl_start_date && as_of_date && hawl_start_date > as_of_date
        errors.add(:hawl_start_date, :after_as_of)
      end

      if hawl_start_date && hawl_due_date && hawl_due_date <= hawl_start_date
        errors.add(:hawl_due_date, :not_after_start)
      end

      return unless hawl_depleted?

      if hawl_restart_date && hawl_start_date && hawl_restart_date <= hawl_start_date
        errors.add(:hawl_restart_date, :not_after_start)
      end

      if hawl_restart_date && as_of_date && hawl_restart_date > as_of_date
        errors.add(:hawl_restart_date, :after_as_of)
      end

      if hawl_restart_date && hawl_restart_due_date && hawl_restart_due_date <= hawl_restart_date
        errors.add(:hawl_restart_due_date, :not_after_start)
      end
    end

    def rate_overrides_well_formed
      (rate_overrides || {}).each do |currency, entry|
        valid = currency.to_s.match?(/\A[A-Z]{3}\z/) && entry.is_a?(Hash) &&
          ExchangeRate.valid_rate?(entry["rate"]) && entry["source_title"].present? &&
          web_link?(entry["source_url"]) && valid_past_date?(entry["on"])
        errors.add(:rate_overrides, :invalid) unless valid
      end
    end

    def valid_past_date?(value)
      date = Date.iso8601(value.to_s)
      date <= local_today
    rescue Date::Error
      false
    end

    # Blank is allowed; anything else must be an http(s) link with a host.
    def web_link?(value)
      return true if value.blank?

      uri = URI.parse(value.to_s)
      uri.is_a?(URI::HTTP) && uri.host.present? && value.to_s.length <= 2048
    rescue URI::InvalidURIError
      false
    end
end

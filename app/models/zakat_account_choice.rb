# One account's place in a user's Zakat report: whether it is included, the
# user's share of it (a percentage, which may be typed as an amount in the
# drawer), any bank interest still mixed into that share, and for a property
# or vehicle why it is held. Every answer starts empty; selecting an account
# for the first report declares nothing.
class ZakatAccountChoice < ApplicationRecord
  PURPOSES = %w[personal rental operating trade saving jewelry grazing].freeze
  # Held for sale, or (land, metal, anything else) kept as savings: these
  # count, at the user's share of their dated value (Fatawa vol. 6, pp. 65-67).
  COUNTED_PURPOSES = %w[trade saving].freeze
  ASSET_KINDS = %w[home land vehicle trade_inventory gold silver sheep_goats cattle camels other].freeze
  METALS = %w[gold silver].freeze
  LIVESTOCK = %w[sheep_goats cattle camels].freeze
  # The purposes each kind of asset can have, in the order the form lists them.
  PURPOSES_BY_KIND = {
    "home" => %w[personal operating rental trade],
    "land" => %w[personal saving operating rental trade],
    "vehicle" => %w[personal operating rental trade],
    "trade_inventory" => %w[trade],
    "gold" => %w[jewelry saving trade],
    "silver" => %w[jewelry saving trade],
    "sheep_goats" => %w[grazing personal operating trade],
    "cattle" => %w[grazing personal operating trade],
    "camels" => %w[grazing personal operating trade],
    "other" => %w[personal operating saving trade]
  }.freeze

  belongs_to :zakat_assessment
  belongs_to :account

  # Kept for reports saved before the share became a percentage; the
  # percentage decides it now (100% all mine, 0% none, anything else partly).
  enum :ownership, {
    all_mine: "all_mine", partly_mine: "partly_mine", none_mine: "none_mine", not_sure: "not_sure"
  }, validate: { allow_nil: true }
  enum :restricted_status, { none: "none", present: "present", unknown: "unknown" }, prefix: :restricted, validate: { allow_nil: true }
  enum :interest_status, { none: "none", present: "present", unknown: "unknown" }, prefix: :interest, validate: { allow_nil: true }
  enum :purpose, PURPOSES.index_by(&:itself), prefix: :purpose, validate: { allow_nil: true }
  enum :asset_kind, ASSET_KINDS.index_by(&:itself), prefix: :kind, validate: { allow_nil: true }

  before_validation :derive_ownership_from_share
  before_validation :clear_inapplicable_values
  before_validation :set_metal_price_currency

  validates :account_id, uniqueness: { scope: :zakat_assessment_id }
  validates :share_percent, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 100 }, allow_nil: true
  validates :interest_amount, numericality: { greater_than: 0 }, allow_nil: true
  validate :share_has_at_most_four_decimals

  # Saved from the Account details drawer: the share and the interest
  # question are both answered, so the account is complete once saved.
  validate :share_answered, on: %i[cash_details asset_details], unless: -> { purpose.present? && !counted_purpose? }
  validates :interest_status, inclusion: { in: %w[none present] }, on: :cash_details, if: -> { share_fraction&.positive? }
  validates :interest_amount, presence: true, on: :cash_details, if: :interest_present?
  validates :purpose, presence: true, on: :asset_details
  validate :purpose_fits_kind, on: :asset_details
  validates :metal_grams, presence: true, numericality: { greater_than: 0 }, on: :asset_details, if: :metal?
  validates :metal_purity, presence: true, numericality: { greater_than: 0, less_than_or_equal_to: 1 }, on: :asset_details, if: :metal?
  # Silver has no published price feed here, so a counted silver holding
  # carries the dated price the user read.
  validates :metal_price_per_gram, :metal_price_on, presence: true, on: :asset_details, if: -> { kind_silver? && counted_purpose? }
  validates :metal_price_per_gram, numericality: { greater_than: 0 }, allow_nil: true
  validates :head_count, presence: true, numericality: { only_integer: true, greater_than: 0 }, on: :asset_details, if: :livestock?

  # The user's fraction of the balance, or nil while it is not known.
  def share_fraction
    return BigDecimal(share_percent.to_s) / 100 if share_percent.present?

    case ownership
    when "all_mine" then BigDecimal("1")
    when "none_mine" then BigDecimal("0")
    end
  end

  # An answer recorded from a date applies to that date and later ones only.
  def ownership_applies_on?(date)
    ownership_effective_on.nil? || ownership_effective_on <= date
  end

  def counted_purpose?
    COUNTED_PURPOSES.include?(purpose)
  end

  def metal? = METALS.include?(asset_kind)
  def livestock? = LIVESTOCK.include?(asset_kind)

  # Grams of pure metal (weight x purity), or nil while either is missing.
  def pure_grams
    metal_grams * metal_purity if metal_grams && metal_purity
  end

  # The kind for an account saved before kinds were asked: a plot is land, any
  # other property a home, a vehicle a vehicle, anything else other.
  def self.kind_for(account, choice = nil)
    return choice.asset_kind if choice&.asset_kind.present?

    case account.accountable_type
    when "Property" then account.accountable.try(:subtype) == "plot" ? "land" : "home"
    when "Vehicle" then "vehicle"
    else "other"
    end
  end

  private
    def set_metal_price_currency
      if metal_price_per_gram
        self.metal_price_currency ||= zakat_assessment&.calculation_currency
      else
        self.metal_price_currency = nil
      end
    end

    def derive_ownership_from_share
      return if share_percent.blank?

      percent = BigDecimal(share_percent.to_s)
      self.ownership = if percent >= 100 then "all_mine"
      elsif percent.zero? then "none_mine"
      else "partly_mine"
      end
    rescue ArgumentError, TypeError
      nil
    end

    def clear_inapplicable_values
      self.interest_amount = nil unless interest_present?
    end

    def purpose_fits_kind
      return if purpose.blank?

      kind = asset_kind.presence || (self.class.kind_for(account) if account)
      errors.add(:purpose, :inclusion) if kind && !PURPOSES_BY_KIND.fetch(kind, PURPOSES).include?(purpose)
    end

    def share_answered
      errors.add(:share_percent, :blank) if share_fraction.nil?
    end

    # The column keeps four decimals and would round anything finer, so the
    # typed value is checked before that happens.
    def share_has_at_most_four_decimals
      raw = share_percent_before_type_cast.to_s.strip
      errors.add(:share_percent, :too_precise) if raw.match?(/\.\d{5,}\z/)
    end
end

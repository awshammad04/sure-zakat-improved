# An asset added from the Zakat report's Add asset picker: it becomes an
# account in Sure (a property, a vehicle or an "other asset", so net worth
# sees it too) and the user's Zakat answers about it, in one step.
#
# Each kind asks only what its Zakat needs: a home, land or vehicle its
# purpose and value; gold or silver its weight, purity and purpose (the value
# can come from the weight); livestock its head count, purpose and value.
class ZakatAssessment::NewAsset
  include ActiveModel::Model
  include ActiveModel::Attributes

  # Purity as a fraction: gold by karat (x/24), silver by fineness (x/1000).
  PURITIES = {
    "gold" => { "24k" => "1", "22k" => "0.9167", "21k" => "0.875", "18k" => "0.75", "14k" => "0.5833", "12k" => "0.5", "9k" => "0.375" },
    "silver" => { "999" => "0.999", "958" => "0.958", "925" => "0.925", "900" => "0.9", "835" => "0.835", "800" => "0.8" }
  }.freeze
  # Where each kind lives in Sure.
  ACCOUNT_TYPES = {
    "home" => [ "Property", { subtype: "apartment" } ],
    "land" => [ "Property", { subtype: "plot" } ],
    "vehicle" => [ "Vehicle", {} ]
  }.freeze

  attribute :kind, :string
  attribute :name, :string
  attribute :value, :decimal
  attribute :currency, :string
  attribute :valued_on, :date
  attribute :purpose, :string
  attribute :share_percent, :decimal, default: 100
  attribute :metal_grams, :decimal
  attribute :metal_purity, :decimal
  attribute :metal_price_per_gram, :decimal
  attribute :metal_price_on, :date
  attribute :head_count, :integer
  attribute :beyond_custom, :boolean, default: false

  attr_accessor :assessment, :user
  attr_reader :account

  validates :kind, inclusion: { in: ZakatAccountChoice::ASSET_KINDS }
  validates :name, presence: true, length: { maximum: 120 }
  validates :purpose, inclusion: { in: ->(asset) { asset.purposes } }
  validates :valued_on, presence: true
  validates :currency, format: { with: /\A[A-Z]{3}\z/ }
  validates :share_percent, numericality: { greater_than: 0, less_than_or_equal_to: 100 }
  validates :value, numericality: { greater_than: 0 }, unless: :metal?
  validates :value, numericality: { greater_than: 0 }, allow_nil: true, if: :metal?
  validates :metal_grams, numericality: { greater_than: 0 }, if: :metal?
  validates :metal_purity, inclusion: { in: ->(asset) { PURITIES.fetch(asset.kind, {}).values.map { |value| BigDecimal(value) } } }, if: :metal?
  validates :metal_price_per_gram, :metal_price_on, presence: true, if: -> { kind == "silver" }
  validates :metal_price_per_gram, numericality: { greater_than: 0 }, allow_nil: true
  validates :head_count, numericality: { only_integer: true, greater_than: 0 }, if: :livestock?
  validate :dates_not_after_report

  def purposes = ZakatAccountChoice::PURPOSES_BY_KIND.fetch(kind, [])
  def metal? = ZakatAccountChoice::METALS.include?(kind)
  def livestock? = ZakatAccountChoice::LIVESTOCK.include?(kind)

  def purity = (metal_purity if metal?)
  def metal_price_currency = assessment&.calculation_currency

  def save
    self.currency ||= assessment.calculation_currency
    return false unless valid?

    amount, valuation_currency = value ? [ value, currency ] : metal_value
    return false if amount.nil?

    ActiveRecord::Base.transaction do
      type, attributes = ACCOUNT_TYPES.fetch(kind, [ "OtherAsset", {} ])
      @account = Account.create_and_sync(
        { family: user.family, owner: user, name: name, balance: amount, currency: valuation_currency,
          accountable_type: type, accountable_attributes: attributes },
        opening_balance_date: valued_on, skip_initial_sync: true
      )
      assessment.account_choices.create!(
        account: @account, included: false, asset_kind: kind, purpose: purpose, share_percent: share_percent,
        metal_grams: (metal_grams if metal?), metal_purity: purity, metal_price_per_gram: (metal_price_per_gram if metal?),
        metal_price_on: (metal_price_on if metal?), head_count: (head_count if livestock?), beyond_custom: (beyond_custom && purpose == "jewelry")
      )
    end
    @account.sync_later
    true
  end

  private
    # Keep the opening valuation in the price's own unit.
    def metal_value
      pure = metal_grams * purity
      price = metal_price_per_gram
      price_currency = metal_price_currency
      if price.nil? && kind == "gold"
        quote = ZakatAssessment::Rates.new(assessment, today: Date.current).quote(ZakatAssessment::Rates::GOLD, on: valued_on)
        price = quote.rate / ZakatAssessment::Nisab::GRAMS_PER_TROY_OUNCE if quote.usable?
        price_currency = quote.target
      end
      return [ (pure * price).round(Money::Currency.new(price_currency).default_precision, BigDecimal::ROUND_HALF_UP), price_currency ] if price

      errors.add(:value, :no_gold_price)
      nil
    end

    def dates_not_after_report
      limit = assessment&.as_of_date
      return unless limit

      errors.add(:valued_on, :after_report) if valued_on && valued_on > limit
      errors.add(:metal_price_on, :after_report) if metal_price_on && metal_price_on > limit
    end
end

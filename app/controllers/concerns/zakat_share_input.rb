# The share fields in the Zakat drawers: the user types either a percentage
# or an amount in the assessment currency, and the other is worked out on the server from the
# account's trusted value on the report date and that date's rate. Only the
# percentage is stored.
module ZakatShareInput
  extend ActiveSupport::Concern

  Share = Data.define(:percent, :amount, :basis, :error)

  private
    def load_zakat_share_value
      source_keys = ZakatAssessment::RateSource.source_keys
      @assessment.read_snapshot do |assessment|
        @assessment = assessment
        @account = yield assessment
        @choice = assessment.account_choices.find_by(account_id: @account.id)
        @reading = ZakatAssessment::CashReader.new(assessment).read_on(@account, assessment.as_of_date)
        @balance = @reading.balance
        rates = ZakatAssessment::Rates.new(assessment, today: Date.current, source_keys: source_keys)
        @quote = rates.quote(@account.currency, on: assessment.as_of_date)
        @converted_value = zakat_share_converted_value(@balance, @quote)
      end
    end

    # The value the share is a part of, in the assessment currency, or nil when it is not known.
    def zakat_share_converted_value(balance, quote)
      return nil if balance.nil? || quote.nil? || !quote.usable?

      balance * quote.rate
    end

    def zakat_share_from_params(values, converted_value)
      basis = values[:share_basis] == "amount" ? "amount" : "percent"
      raw = (basis == "amount" ? values[:share_amount] : values[:share_percent]).to_s.strip
      return Share.new(percent: nil, amount: nil, basis: basis, error: nil) if raw.blank?

      number = BigDecimal(raw)
      if basis == "amount"
        return Share.new(percent: nil, amount: number, basis: basis, error: :needs_balance) if converted_value.nil? || !converted_value.positive?
        return Share.new(percent: nil, amount: number, basis: basis, error: :amount_out_of_range) if number.negative? || number > converted_value

        Share.new(percent: (number / converted_value * 100).round(4), amount: number, basis: basis, error: nil)
      else
        return Share.new(percent: number, amount: nil, basis: basis, error: :percent_out_of_range) if number.negative? || number > 100

        Share.new(percent: number, amount: (converted_value * number / 100 if converted_value), basis: basis, error: nil)
      end
    rescue ArgumentError
      Share.new(percent: nil, amount: nil, basis: basis, error: :not_a_number)
    end

    # Applies the typed share to the choice; true when it could be read.
    def apply_zakat_share(choice, values, converted_value)
      share = zakat_share_from_params(values, converted_value)
      if share.error
        choice.errors.add(:share_percent, share.error)
        false
      else
        choice.share_percent = share.percent
        true
      end
    end
end

# A dated exchange rate the user enters, with its source, for a currency the
# report needs but no provider could quote for the date. It makes the result
# an estimate. Only currencies the report actually uses can be set.
class ZakatReports::RatesController < ApplicationController
  include ZakatReportScoped

  before_action :set_currency

  def edit
    @override = @assessment.rate_override_for(@currency, @assessment.as_of_date) || { on: @assessment.as_of_date }
  end

  def update
    on = zakat_date_param(params[:rate], :on)
    rate = params.dig(:rate, :rate).to_s.strip
    title = params.dig(:rate, :source_title).to_s.strip
    url = params.dig(:rate, :source_url).to_s.strip

    @errors = []
    @errors << :rate unless ExchangeRate.valid_rate?(rate)
    @errors << :on unless on.is_a?(Date) && on.between?(@assessment.as_of_date - ZakatAssessment::Rates::MAX_QUOTE_AGE_DAYS, @assessment.as_of_date)
    @errors << :source_title if title.blank?

    if @errors.empty?
      @assessment.set_rate_override(@currency, rate: BigDecimal(rate), on: on, source_title: title, source_url: url)
      return back_to_report(anchor: "zakat-details", notice: t(".saved")) if @assessment.save
      @errors << :source_url
    end

    @override = { rate: rate, on: (on if on.is_a?(Date)), source_title: title, source_url: url }
    render :edit, status: :unprocessable_entity
  end

  def destroy
    @assessment.clear_rate_override(@currency)
    @assessment.save!
    back_to_report(anchor: "zakat-details", notice: t(".removed"))
  end

  private
    def set_currency
      @currency = params[:currency].to_s.upcase
      used = zakat_evaluation.manual_rate_quotes.map(&:base) + @assessment.rate_overrides.to_h.keys
      raise ActiveRecord::RecordNotFound unless used.include?(@currency) && @currency != ZakatAssessment::Rates::GOLD
    end
end

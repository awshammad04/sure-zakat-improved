# The user's assets in their Zakat report: adding one (it becomes an account
# in Sure, see ZakatAssessment::NewAsset), and for each one why it is held,
# the facts its kind needs and, when it counts, the user's share. Only the
# user's own assets are reachable; any other id is a plain 404.
class ZakatReports::AssetsController < ApplicationController
  include ZakatReportScoped
  include ZakatShareInput

  before_action :load_value, only: %i[edit preview update]

  def new
    @asset = ZakatAssessment::NewAsset.new(kind: params[:kind].presence_in(ZakatAccountChoice::ASSET_KINDS),
                                            valued_on: @assessment.as_of_date, currency: @assessment.calculation_currency)
    @asset.assessment = @assessment
  end

  def create
    @asset = ZakatAssessment::NewAsset.new(new_asset_params)
    @asset.assessment = @assessment
    @asset.user = Current.user
    if @asset.save
      back_to_report(anchor: "zakat-assets", notice: t(".added", name: @asset.name))
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
  end

  def preview
    share = zakat_share_from_params(params, @converted_value)
    render partial: "zakat_reports/shares/preview", locals: { share: share, account: @account, balance: @balance, quote: @quote }
  end

  def update
    values = params.require(:zakat_account_choice)
    @choice.assign_attributes(values.permit(:purpose, :ownership_effective_on, :beyond_custom, :metal_grams, :metal_purity,
                                            :metal_price_per_gram, :metal_price_on, :head_count))
    @choice.asset_kind ||= ZakatAccountChoice.kind_for(@account)

    share_read = !@choice.counted_purpose? || apply_zakat_share(@choice, values, @converted_value)
    if share_read && @choice.save(context: :asset_details)
      back_to_report(anchor: "zakat-assets", notice: t(".saved", name: @account.name))
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private
    def new_asset_params
      params.require(:zakat_assessment_new_asset).permit(
        :kind, :name, :value, :currency, :valued_on, :purpose, :share_percent, :metal_grams, :metal_purity,
        :metal_price_per_gram, :metal_price_on, :head_count, :beyond_custom
      )
    end

    # A property or vehicle is not "included" like a cash account; its
    # purpose decides whether it counts.
    def new_choice
      ZakatAccountChoice.new(zakat_assessment_id: @assessment.id, account_id: @account.id, included: false)
    end

    # Its value on the report date from Sure's valuations, and that date's rate.
    def load_value
      load_zakat_share_value { |assessment| assessment.eligible_assets.includes(:accountable).find(params[:account_id]) }
      @choice ||= new_choice
    end
end

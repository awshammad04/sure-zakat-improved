module ZakatReportsHelper
  # Rules behind every result and the sources each rests on (spec §4, §22).
  ZAKAT_RULE_SOURCES = {
    "R01" => %w[S03 S05],
    "R02" => %w[S04 S06],
    "R03" => %w[S04],
    "R04" => %w[S07 S22],
    "R05" => %w[S07 S08],
    "R06" => %w[S07],
    "R07" => %w[S24 S25],
    "R15" => %w[S15 S20],
    "R16" => %w[S06 S23]
  }.freeze

  ZAKAT_SOURCE_URLS = {
    "S03" => ZakatAssessment::Nisab::PUBLICATIONS.first.url,
    "S04" => "https://www.darifta.ps/fatawa/showfatwa.php?subfatwa=حكم+زكاة+المال+المختلط",
    "S05" => "https://www.darifta.ps/fatawa/showfatwa.php?subfatwa=تقدير+نصاب+زكاة+النقود",
    "S06" => "https://darifta.ps/fatawa/showfatwa.php?subfatwa=حكم+زكاة+مال+تم+العثور+عليه+لاحقًا",
    "S07" => "https://darifta.ps/press/fatawa6/fatawa6.pdf#page=65",
    "S08" => "https://www.darifta.ps/fatawa/showfatwa.php?subfatwa=زكاة+الأرض+المعدة+للتجارة",
    "S15" => "https://www.fatawah.net/topic-details/fatwah/189/__",
    "S20" => "https://journals.iugaza.edu.ps/index.php/IUGJSLS/article/download/8649/3652/0#page=17",
    "S21" => "https://www.darifta.ps/majles/show.php?id=473#page=1",
    "S22" => "https://www.darifta.ps/israamagazine/116/116/files/israa-116.pdf#page=56",
    "S23" => "https://www.islamweb.net/ar/fatwa/228949/"
  }.freeze

  ZAKAT_PROVIDER_URLS = {
    ZakatAssessment::RateSource::PMA_KEY => "https://www.pma.ps/currency-exchange-rates",
    "frankfurter" => "https://frankfurter.dev"
  }.freeze

  VERDICT_TONES = {
    zakat_due: :indigo,
    estimated: :amber,
    hawl_in_progress: :gray,
    below_nisab: :green,
    updating: :gray,
    review_needed: :amber
  }.freeze

  ASSET_TYPES = %w[Property Vehicle OtherAsset].freeze

  # "8,000.000 JOD": the currency's own minor units and its ISO code, never a
  # symbol.
  def zakat_amount(amount, currency, negative: false, css: nil)
    return tag.span(t("zakat_reports.common.unavailable"), class: "text-secondary") if amount.nil?

    tag.span(zakat_amount_text(amount, currency, negative: negative), class: class_names("whitespace-nowrap tabular-nums", css))
  end

  def zakat_amount_text(amount, currency, negative: false)
    precision = zakat_precision(currency)
    rounded = BigDecimal(amount.to_s).round(precision, BigDecimal::ROUND_HALF_UP)
    number = number_with_precision(rounded.abs, precision: precision, delimiter: ",", separator: ".")
    sign = (negative && rounded.nonzero?) || rounded.negative? ? "−" : ""
    "#{sign}#{number} #{currency}"
  end

  def zakat_precision(currency)
    Money::Currency.new(currency).default_precision
  rescue Money::Currency::UnknownCurrencyError
    2
  end

  # "1 USD = 0.709 JOD", the direction every rate is used in.
  def zakat_rate_text(quote)
    rate = number_with_precision(quote.rate, precision: 8, significant: true, strip_insignificant_zeros: true, delimiter: ",")
    unit = quote.base == ZakatAssessment::Rates::GOLD ? t("zakat_reports.details.gold_unit") : "1 #{quote.base}"
    tag.span("#{unit} = #{rate} #{quote.target}", class: "whitespace-nowrap tabular-nums privacy-sensitive")
  end

  def zakat_percent(fraction)
    number_with_precision(fraction * 100, precision: 4, strip_insignificant_zeros: true) + "%"
  end

  def zakat_gregorian(date)
    month = t("zakat_reports.calendar.gregorian_months")[date.month - 1]
    "#{date.day} #{month} #{date.year}"
  end

  def zakat_hijri(date, offset: @assessment&.hijri_offset_days || 0)
    return "" unless ZakatAssessment::SUPPORTED_DATES.cover?(date)

    hijri = ZakatAssessment::Hijri.from_date(date, offset: offset)
    month = t("zakat_reports.calendar.hijri_months.#{hijri.month_key}")
    t("zakat_reports.calendar.hijri_format", day: hijri.day, month: month, year: hijri.year)
  end

  # Gregorian first, Hijri in parentheses, everywhere a report date is shown.
  def zakat_date(date, offset: @assessment&.hijri_offset_days || 0)
    return t("zakat_reports.common.unavailable") if date.nil?

    hijri = zakat_hijri(date, offset: offset)
    hijri.blank? ? zakat_gregorian(date) : "#{zakat_gregorian(date)} (#{hijri})"
  end

  def zakat_verdict_tone(result)
    VERDICT_TONES.fetch(result.verdict, :gray)
  end

  def zakat_asset?(account)
    account.respond_to?(:accountable_type) && ASSET_TYPES.include?(account.accountable_type)
  end

  def zakat_reason_text(reason)
    subject = reason.subject
    name = subject.respond_to?(:name) ? subject.name : nil
    currency = subject.respond_to?(:currency) ? subject.currency : (subject if subject.is_a?(String))
    t("zakat_reports.reasons.#{reason.key}", name: name, target: @assessment.calculation_currency, currency: currency,
      date: zakat_gregorian(@assessment.as_of_date), default: t("zakat_reports.reasons.fallback"))
  end

  # The button that fixes a reason, next to it: [label, path, link options].
  def zakat_reason_fix(reason)
    subject = reason.subject
    drawer = { data: { turbo_frame: "drawer", turbo_prefetch: false } }

    case reason.key
    when :ownership_unanswered, :ownership_not_for_date, :share_unanswered
      [ t("zakat_reports.fixes.set_share"), zakat_details_path(subject), drawer ]
    when :details_unanswered, :interest_amount_missing, :interest_exceeds_share, :metal_details_missing, :metal_price_missing, :metal_price_after_date
      [ t("zakat_reports.fixes.answer"), zakat_details_path(subject), drawer ]
    when :purpose_unanswered, :purpose_not_for_date
      [ t("zakat_reports.fixes.set_purpose"), zakat_details_path(subject), drawer ]
    when :livestock_needs_review, :jewelry_needs_review, :silver_own_nisab
      [ t("zakat_reports.fixes.review_asset"), zakat_details_path(subject), drawer ]
    when :missing_valuation
      [ t("zakat_reports.fixes.add_valuation"), new_valuation_path(account_id: subject.id), { data: { turbo_frame: "modal" } } ]
    when :no_balance_basis, :missing_balance, :unproven_basis
      [ t("zakat_reports.fixes.add_balance"), new_valuation_path(account_id: subject.id), { data: { turbo_frame: "modal" } } ]
    when :unreflected_activity, :foreign_currency_activity, :negative_balance
      [ t("zakat_reports.fixes.open_account"), account_path(subject), {} ]
    when :rate_unsupported, :rate_unavailable, :rate_stale
      currency = subject.respond_to?(:currency) ? subject.currency : subject
      [ t("zakat_reports.fixes.enter_rate", currency: currency), edit_zakat_report_rate_path(currency), drawer ]
    when :new_accounts, :selection_needs_review, :transfer_gap, :no_accounts
      [ t("zakat_reports.fixes.review_accounts"), "#zakat-accounts", {} ]
    when :coverage_unconfirmed
      [ t("zakat_reports.fixes.review_coverage"), "#zakat-coverage", {} ]
    when :debt_review
      [ t("zakat_reports.fixes.review_debt"), edit_zakat_report_debt_decision_path(account_id: subject.account.id, due_on: subject.due_on.iso8601), drawer ]
    when :debts_unconfirmed, :debts_changed
      [ t("zakat_reports.fixes.review_debts"), "#zakat-debts", {} ]
    when :balances_behind
      [ t("zakat_reports.fixes.sync"), "#zakat-sync", {} ]
    end
  end

  def zakat_details_path(account)
    zakat_asset?(account) ? edit_zakat_report_asset_path(account) : edit_zakat_report_account_path(account)
  end

  # A small button for a fix, the same everywhere it appears.
  def zakat_fix_button(reason, css: nil, primary: false)
    label, path, options = zakat_reason_fix(reason)
    return nil unless label

    options = (options || {}).deep_merge(data: { testid: "zakat-primary-action" }) if primary
    render DS::Link.new(text: label, href: path, variant: primary ? :primary : :outline,
                       size: primary ? :md : :sm, class: css, **(options || {}))
  end

  def zakat_result_action(evaluation)
    result = evaluation.result
    label, path, options = case result.verdict
    when :updating, :below_nisab
      [ t("zakat_reports.show.update_accounts"), "#zakat-accounts", {} ]
    when :review_needed
      [ t("zakat_reports.result.review_inputs"), "#zakat-inputs", {} ]
    else
      if result.hawl.due_date && result.hawl.due_date <= result.as_of
        label = result.hawl.due_date < result.as_of ? t("zakat_reports.conditions.view_due_date") : t("zakat_reports.hawl_chart.past_years")
        [ label, zakat_report_past_years_path(year: result.hawl.due_date.iso8601), {} ]
      else
        [ t("zakat_reports.result.review_hawl"), edit_zakat_report_hawl_path, { data: { turbo_frame: "drawer", turbo_prefetch: false } } ]
      end
    end
    render DS::Link.new(text: label, href: path, variant: :primary,
                       **options.deep_merge(data: { testid: "zakat-primary-action" }))
  end

  def zakat_condition_text(condition, evaluation, concise: false)
    hawl = evaluation.result.hawl
    scope = concise ? "result.conditions" : "conditions"
    t("zakat_reports.#{scope}.#{condition}",
      due_date: hawl.due_date && zakat_date(hawl.due_date),
      start_date: hawl.start_date && zakat_date(hawl.start_date),
      nisab: t("zakat_reports.nisab.kinds.#{evaluation.nisab.kind || :gold_estimate}"))
  end

  ZakatCalculationRow = Data.define(:key, :label, :value)

  def zakat_calculation_rows(evaluation)
    result = evaluation.result
    currency = result.currency
    unknown = t("zakat_reports.details.not_known")
    rows = zakat_wealth_parts(evaluation).each_with_index.map do |part, index|
      value = part.amount ? "#{"+" if index.positive?}#{zakat_amount_text(part.amount, currency)}" : unknown
      ZakatCalculationRow.new(key: part.key, label: t("zakat_reports.details.lines.#{part.key}"), value: value)
    end
    [ [ :debts, result.debt_total ], [ :base, result.base ] ].each do |key, amount|
      fallback = key == :base ? t("zakat_reports.details.not_worked_out") : unknown
      rows << ZakatCalculationRow.new(key: key, label: t("zakat_reports.details.lines.#{key}"),
                                     value: amount ? zakat_amount_text(amount, currency, negative: key == :debts) : fallback)
    end
    amount = if result.amount
      zakat_amount_text(result.amount, currency)
    elsif result.verdict == :below_nisab
      t("zakat_reports.details.zakat_none")
    elsif result.verdict == :hawl_in_progress && result.hawl.due_date
      t("zakat_reports.details.zakat_not_yet", date: zakat_short_date(result.hawl.due_date))
    else
      t("zakat_reports.details.not_worked_out")
    end
    rows << ZakatCalculationRow.new(key: :zakat,
                                   label: t("zakat_reports.details.lines.zakat.#{result.verdict}", default: t("zakat_reports.details.lines.zakat.default")), value: amount)
  end

  # A line's last column is its converted contribution or the reason it is unavailable.
  def zakat_line_status(line, amount, currency)
    if line.ok?
      zakat_amount(amount, currency)
    else
      tag.span(t("zakat_reports.line_reasons.#{line.reason}", default: t("zakat_reports.line_reasons.fallback")), class: "text-warning")
    end
  end

  def zakat_share_label(choice)
    fraction = choice&.share_fraction
    return t("zakat_reports.accounts.share.unanswered") if fraction.nil?
    return t("zakat_reports.accounts.share.not_for_date") unless choice.ownership_applies_on?(@assessment.as_of_date)
    return t("zakat_reports.accounts.share.all_mine") if fraction >= 1
    return t("zakat_reports.accounts.share.none_mine") if fraction.zero?

    t("zakat_reports.accounts.share.partly", percent: zakat_percent(fraction))
  end

  # A source with no online copy linked (S24, S25) is named as plain text.
  def zakat_source_link(source_id)
    url = ZAKAT_SOURCE_URLS[source_id]
    return t("zakat_reports.sources.#{source_id}") if url.nil?

    link_to t("zakat_reports.sources.#{source_id}"), url, target: "_blank", rel: "noopener noreferrer", class: "underline text-link"
  end

  # Only http(s) links that passed validation are rendered as links.
  def zakat_external_link(title, url)
    return title if url.blank?

    link_to title, url, target: "_blank", rel: "noopener noreferrer nofollow", class: "underline text-link"
  end

  def zakat_provider_name(key)
    t("zakat_reports.providers.#{key.to_s.tr(":", "_")}", default: key.to_s)
  end

  def zakat_quote_provenance(quote)
    status = quote.series? ? :series : quote.status
    parts = [ t("zakat_reports.details.quote_status.#{status}", date: quote.quoted_on && zakat_gregorian(quote.quoted_on)) ]
    if quote.provider
      parts << zakat_external_link(zakat_provider_name(quote.provider), ZAKAT_PROVIDER_URLS[quote.provider])
    elsif quote.status == :override
      parts << zakat_external_link(quote.source_title, quote.source_url)
    end
    parts << t("zakat_reports.details.retrieved", time: l(quote.retrieved_at, format: :short)) if quote.retrieved_at
    safe_join(parts, " · ")
  end

  # The counted wealth before debts, by category, in a fixed order with fixed
  # colours (checked for colour-blind separation and contrast in light and
  # dark): cash, gold and silver, and other assets held for sale or kept as
  # savings. Each part is nil while it isn't known; a category with nothing
  # in it is left out.
  ZakatWealthPart = Data.define(:key, :amount, :stroke, :swatch)
  ZAKAT_WEALTH_COLOURS = {
    cash: [ "text-blue-500", "bg-blue-500" ],
    metals: [ "text-yellow-500 theme-dark:text-yellow-600", "bg-yellow-500 theme-dark:bg-yellow-600" ],
    held: [ "text-pink-600", "bg-pink-600" ]
  }.freeze

  def zakat_wealth_parts(evaluation)
    metals, others = evaluation.asset_lines.partition { |line| line.choice&.metal? }
    # A category is unknown only while one of its own assets is; one with no
    # asset that could count (no gold or silver at all) is left out.
    part = ->(lines) do
      next nil unless lines.all?(&:ok?)

      lines.select { |line| line.counted? && line.held }.sum(BigDecimal("0"), &:converted_contribution)
    end
    amounts = {
      cash: (evaluation.account_lines.all?(&:ok?) ? evaluation.known_cash_total : nil),
      metals: part.(metals),
      held: part.(others)
    }
    amounts.filter_map do |key, amount|
      next if amount&.zero? && key != :cash

      ZakatWealthPart.new(key: key, amount: amount, stroke: ZAKAT_WEALTH_COLOURS[key][0], swatch: ZAKAT_WEALTH_COLOURS[key][1])
    end
  end

  # The ring's segments: [part, length, offset] on a circle of `circumference`,
  # each shortened by a small gap so neighbours read apart.
  def zakat_ring_segments(parts, circumference, gap: 2)
    known = parts.select { |part| part.amount&.positive? }
    total = known.sum(BigDecimal("0"), &:amount)
    return [] unless total.positive?

    offset = 0.0
    known.map do |part|
      length = (part.amount / total * circumference).to_f
      drawn = known.size > 1 ? [ length - gap, 0.5 ].max : length
      segment = [ part, drawn.round(2), (-offset).round(2) ]
      offset += length
      segment
    end
  end

  # Where a marker sits on a 0..scale bar, as a CSS inset percentage.
  def zakat_bar_percent(value, scale)
    return 0 if value.nil? || scale.nil? || scale.zero?

    [ [ (value / scale * 100).to_f, 0 ].max, 100 ].min.round(2)
  end

  # A Hawl year's payment state, kept apart from its calculation: paid,
  # partly paid or unpaid against a known amount due; nil when nothing is
  # due or the amount is not known yet (the calculation status says why).
  def zakat_payment_status(due, paid)
    return nil if due.nil? || !due.positive?
    return :paid if paid >= due

    paid.positive? ? :partly_paid : :unpaid
  end

  # Which set of purpose labels and rulings an asset kind uses.
  def zakat_asset_group(kind)
    if ZakatAccountChoice::METALS.include?(kind) then "metal"
    elsif ZakatAccountChoice::LIVESTOCK.include?(kind) then "livestock"
    else "property"
    end
  end

  ZAKAT_ASSET_ICONS = {
    "home" => "home", "land" => "map", "vehicle" => "car", "trade_inventory" => "package", "gold" => "gem", "silver" => "coins",
    "sheep_goats" => "paw-print", "cattle" => "beef", "camels" => "tent", "other" => "box"
  }.freeze

  def zakat_asset_icon(kind)
    ZAKAT_ASSET_ICONS.fetch(kind, "box")
  end

  # The eligible base as a percentage of Nisab, cut (not rounded) to one
  # decimal so a base just under Nisab never reads 100%.
  def zakat_nisab_percent(base, nisab)
    return nil if base.nil? || nisab.nil? || !nisab.positive?

    (base * 1000 / nisab).floor / BigDecimal("10")
  end

  # The day-by-day chart under the Nisab and Hawl cards: the user's share of
  # cash and stock held for sale against that day's Nisab, over the Hawl year
  # the report date belongs to (from a month before it to the later of its
  # end and the report date), or the last year read when the Hawl is
  # unknown. nil until the records have been read.
  HawlChart = Data.define(:data, :rows)

  def zakat_hawl_chart_comparison(point, currency)
    return t("zakat_reports.hawl_chart.table.unknown") unless point.wealth && point.nisab

    gap = point.wealth - point.nisab
    key = gap.negative? ? :below : :above
    t("zakat_reports.hawl_chart.table.#{key}", amount: zakat_amount_text(gap.abs, currency))
  end

  def zakat_hawl_chart(evaluation)
    series = evaluation.hawl_series
    return nil if series.empty?

    info = evaluation.hawl_info
    as_of = @assessment.as_of_date
    from, to = if info
      [ [ info.cycle_start - 30, series.first.date ].max, [ info.due, as_of ].max ]
    else
      [ [ as_of - 365, series.first.date ].max, as_of ]
    end
    points = series.select { |point| point.date.between?(from, as_of) }
    return nil if points.empty?

    data = {
      currency: evaluation.currency, precision: zakat_precision(evaluation.currency),
      from: from.iso8601, to: to.iso8601, as_of: as_of.iso8601,
      points: points.map { |point| zakat_hawl_chart_point(point) },
      hawl: info && { start: info.cycle_start.iso8601, due: info.due.iso8601, days: (info.due - info.cycle_start).to_i },
      markers: zakat_hawl_chart_markers(info, as_of),
      hijri_months: zakat_hijri_months(from, to),
      labels: t("zakat_reports.hawl_chart.js"),
      aria: t("zakat_reports.hawl_chart.aria", from: zakat_gregorian(from), to: zakat_gregorian(to))
    }
    HawlChart.new(data: data, rows: zakat_hawl_chart_rows(points, info, as_of))
  end

  # The same day-by-day chart for one completed Hawl year on Review past
  # years: from two weeks before it began to its anniversary, with its start
  # and completion marked. nil when the records hold no day of it.
  def zakat_past_year_chart(evaluation, year)
    series = evaluation.hawl_series
    return nil if series.empty?

    from = [ year.start - 14, series.first.date ].max
    points = series.select { |point| point.date.between?(from, year.end_on) }
    return nil if points.empty?

    data = {
      currency: evaluation.currency, precision: zakat_precision(evaluation.currency),
      from: from.iso8601, to: year.end_on.iso8601, as_of: year.end_on.iso8601,
      points: points.map { |point| zakat_hawl_chart_point(point) },
      hawl: { start: year.start.iso8601, due: year.end_on.iso8601, days: (year.end_on - year.start).to_i },
      markers: [
        zakat_chart_marker(year.start, "start", t("zakat_reports.past_years.chart.started")),
        zakat_chart_marker(year.end_on, "due", t("zakat_reports.past_years.chart.completed"))
      ],
      hijri_months: zakat_hijri_months(from, year.end_on),
      labels: t("zakat_reports.hawl_chart.js"),
      aria: t("zakat_reports.past_years.chart.aria", from: zakat_gregorian(from), to: zakat_gregorian(year.end_on))
    }
    month_ends = points.group_by { |point| [ point.date.year, point.date.month ] }.values.map(&:last)
    rows = (month_ends + points.select { |point| [ year.start, year.end_on ].include?(point.date) }).uniq(&:date).sort_by(&:date)
    HawlChart.new(data: data, rows: rows)
  end

  private
    def zakat_hawl_chart_point(point)
      gap = point.wealth - point.nisab if point.wealth && point.nisab
      { d: point.date.iso8601, w: point.wealth&.to_f,
        n: point.nisab&.to_f, gap: gap&.to_f, h: zakat_hijri(point.date) }
    end

    # The dates marked on the chart, each with its own short date so the
    # report date and the Hawl's completion read apart; on the same day they
    # are one marker.
    def zakat_hawl_chart_markers(info, as_of)
      markers = []
      if info
        start_label = info.cycle_start == info.start ? :reached : :anniversary
        markers << zakat_chart_marker(info.cycle_start, "start", t("zakat_reports.hawl_chart.markers.#{start_label}"))
      end
      if info&.due == as_of
        markers << zakat_chart_marker(as_of, "as_of_due", t("zakat_reports.hawl_chart.markers.as_of_due"))
      else
        markers << zakat_chart_marker(as_of, "as_of", t("zakat_reports.hawl_chart.markers.as_of"))
        markers << zakat_chart_marker(info.due, "due", t("zakat_reports.hawl_chart.markers.due")) if info
      end
      markers
    end

    def zakat_chart_marker(date, kind, label)
      { date: date.iso8601, kind: kind, label: label, when: zakat_short_date(date) }
    end

    # "29 Nov 2026", for labels with little room.
    def zakat_short_date(date)
      month = t("zakat_reports.calendar.gregorian_months")[date.month - 1]
      "#{date.day} #{month[0, 3]} #{date.year}"
    end

    # Month ends and the Hawl and report dates make the series readable
    # without interacting with the chart.
    def zakat_hawl_chart_rows(points, info, as_of)
      key_dates = [ info&.cycle_start, as_of ].compact
      month_ends = points.group_by { |point| [ point.date.year, point.date.month ] }.values.map(&:last)
      (month_ends + points.select { |point| key_dates.include?(point.date) }).uniq(&:date).sort_by(&:date)
    end

    # The Hijri months overlapping from..to, each cut to that range.
    def zakat_hijri_months(from, to)
      offset = @assessment.hijri_offset_days
      start = ZakatAssessment::Hijri.from_date(from, offset: offset)
      year, month = start.year, start.month
      months = []
      loop do
        next_year, next_month = month == 12 ? [ year + 1, 1 ] : [ year, month + 1 ]
        first = ZakatAssessment::Hijri.new(year, month, 1)
        last_day = ZakatAssessment::Hijri.new(next_year, next_month, 1).to_date(offset: offset) - 1
        months << { from: [ first.to_date(offset: offset), from ].max.iso8601, to: [ last_day, to ].min.iso8601,
                    name: "#{t("zakat_reports.calendar.hijri_months.#{first.month_key}")} #{year}",
                    short: t("zakat_reports.hawl_chart.hijri_short.#{first.month_key}") }
        break if last_day >= to

        year, month = next_year, next_month
      end
      months
    end
end

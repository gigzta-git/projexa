# frozen_string_literal: true

# The Cash flow control overview for a project's cash flow: the numbers and
# attention points a project manager looks at first. It only reads the existing
# forecast facts — delays, variations, certificates and the trade plan — and
# never changes the forecast.
class CashFlowDashboard
  include Rails.application.routes.url_helpers

  Action = Struct.new(:title, :detail, :href, :tone, :symbol, keyword_init: true)
  Change = Struct.new(:kind, :title, :detail, :badge, :tone, :occurred_at, keyword_init: true)
  CumulativeRow = Struct.new(:month, :baseline_cents, :forecast_cents, keyword_init: true)

  attr_reader :project, :cash_flow, :result, :cash_forecast

  def initialize(project, cash_flow:, result: nil)
    @project = project
    @cash_flow = cash_flow
    @result = result || CashFlowForecast.new(project).call
    @cash_forecast = ProjectForecast.for(project, result: @result, side: :forecast, cash_flow: cash_flow)
  end

  def projected_total_cents = cash_forecast.projected_cents
  def forecast_total_cents = result.forecast_total_cents
  def baseline_total_cents = result.baseline_total_cents

  def revised_contract_sum_cents
    @revised_contract_sum_cents ||= begin
      latest = latest_certificate
      contract_base = if latest && latest.contract_total_cents.to_i.positive?
                        latest.contract_total_cents
      else
                        result.baseline_total_cents
      end
      contract_base + result.variation_total_cents
    end
  end

  def variance_cents
    projected_total_cents - revised_contract_sum_cents
  end

  def latest_certificate
    return @latest_certificate if defined?(@latest_certificate)

    @latest_certificate = project.payment_certificates.confirmed.latest_first.first
  end

  def cumulative_rows
    @cumulative_rows ||= begin
      running_base = 0
      running_forecast = 0
      result.months.sort.map do |month|
        running_base += result.baseline_by_month[month].to_i
        running_forecast += result.forecast_by_month[month].to_i
        CumulativeRow.new(month: month, baseline_cents: running_base, forecast_cents: running_forecast)
      end
    end
  end

  def lowest_row
    return @lowest_row if defined?(@lowest_row)

    @lowest_row = cumulative_rows.min_by(&:forecast_cents)
  end

  def peak_funding_cents
    [ -(lowest_row&.forecast_cents || 0), 0 ].max
  end

  def actions
    @actions ||= begin
      items = []
      certificate = latest_certificate
      if certificate && certificate.difference_cents != 0
        difference = certificate.difference_cents
        items << Action.new(
          title: "Follow up certificate #{certificate.number}",
          detail: "Assessed #{money(difference.abs)} #{difference.negative? ? 'below' : 'above'} claim · " \
                  "payment due #{certificate.payment_due_on.strftime('%d %b')}",
          href: project_payment_certificate_path(project, certificate),
          tone: "red", symbol: "!"
        )
      end

      drafts = project.payment_certificates.where(confirmed_at: nil).count
      if drafts.positive?
        items << Action.new(
          title: "#{drafts} draft certificate#{'s' unless drafts == 1} awaiting confirmation",
          detail: "Confirm #{drafts == 1 ? 'it' : 'them'} to apply to the forecast",
          href: project_payment_certificates_path(project),
          tone: "amber", symbol: "!"
        )
      end

      total_trades = project.trades.count
      dated_trades = project.trades.joins(:activity_links).distinct.count
      if total_trades.positive? && dated_trades < total_trades
        missing = total_trades - dated_trades
        items << Action.new(
          title: "#{missing} trade#{'s' unless missing == 1} not dated from the programme",
          detail: "Cash timing is money-derived for #{missing == 1 ? 'this trade' : 'these trades'}",
          href: project_trade_disciplines_path(project),
          tone: "teal", symbol: "?"
        )
      end

      over_budget = project.trades.includes(:trade_costs).select(&:over_budget?).size
      if over_budget.positive?
        items << Action.new(
          title: "#{over_budget} trade#{'s' unless over_budget == 1} over budget",
          detail: "Review the monthly spread in Summary",
          href: summary_project_cash_flow_path(project, cash_flow),
          tone: "amber", symbol: "!"
        )
      end

      items.first(3)
    end
  end

  def recent_changes
    @recent_changes ||= begin
      changes = []

      project.delays.each do |delay|
        changes << Change.new(
          kind: "Delay",
          title: delay.label.presence || delay.kind_label,
          detail: "#{delay.kind_label} · #{delay.method_label} · moves cash timing, no cost change",
          badge: delay.days_label,
          tone: "neutral",
          occurred_at: delay.updated_at
        )
      end

      project.project_variations.each do |variation|
        cents = variation.amount_cents.to_i
        changes << Change.new(
          kind: "Variation",
          title: variation.description,
          detail: "#{variation.effect_label} · #{variation.window_label}",
          badge: signed_money(cents),
          tone: cents.negative? ? "down" : "up",
          occurred_at: variation.updated_at
        )
      end

      project.payment_certificates.confirmed.each do |certificate|
        difference = certificate.difference_cents
        changes << Change.new(
          kind: "Certificate",
          title: certificate.label,
          detail: "Assessed #{money(certificate.assessed_cents)} this claim · " \
                  "#{money(certificate.assessed_to_date_cents)} certified to date",
          badge: difference.zero? ? "As claimed" : signed_money(difference),
          tone: difference.zero? ? "ok" : "down",
          occurred_at: certificate.confirmed_at || certificate.updated_at
        )
      end

      changes.sort_by { |change| -change.occurred_at.to_f }.first(3)
    end
  end

  private

  def money(cents)
    Money.new(cents.to_i, project.money_currency).format
  end

  def signed_money(cents)
    return money(0) if cents.to_i.zero?

    "#{cents.to_i.positive? ? '+' : '−'}#{money(cents.to_i.abs)}"
  end
end

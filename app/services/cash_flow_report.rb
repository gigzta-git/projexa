# frozen_string_literal: true

# The project cash flow report: a PDF of what the money does, month by month — the
# baseline as imported, and the forecast with the project's recorded delays applied,
# under the project's stance.
#
# Laid out in Ruby with Prawn (no browser on the server). Text is deliberately ASCII:
# the built-in PDF fonts have no arrows or delta glyphs, and a report is worth more
# than a nice symbol.
class CashFlowReport
  include Prawn::View

  NAVY = "14263D"
  TEAL = "168C83"
  MUTED = "4A5568"
  HAIRLINE = "C3CBD9"

  def initialize(project)
    @project = project
    @result = CashFlowForecast.new(project).call
    @forecast = ProjectForecast.for(project, result: @result, side: :forecast)
    build
  end

  # A4 landscape: the monthly table needs the width.
  def document
    @document ||= Prawn::Document.new(page_size: "A4", page_layout: :landscape,
                                      margin: [ 34, 34, 44, 34 ])
  end

  def filename
    "#{@project.name.parameterize}-cash-flow.pdf"
  end

  private

  def build
    title_block
    summary_block
    monthly_table
    discipline_table
    delays_list if @result.delayed_rows.any?
    footer
  end

  def title_block
    font_size(18) do
      text @project.name, style: :bold, color: NAVY
    end
    move_down 2
    font_size(10) do
      text subtitle, color: MUTED
    end
    move_down 6
    stroke_horizontal_rule
    stroke_color HAIRLINE
    stroke_horizontal_rule
    move_down 14
  end

  def subtitle
    bits = []
    bits << "Client: #{@project.client_name}" if @project.client_name.present?
    bits << "Baseline and forecast"
    bits << "Stance: #{@project.forecast_stance} (#{percent(@forecast.contingency_pct)} allowance)"
    bits << "Currency: #{@project.currency}"
    bits << "Prepared #{Date.current.strftime('%d %b %Y')}"
    bits.join("   |   ")
  end

  def summary_block
    figures = [ [ "Costed trades", money(@forecast.committed_cents) ] ]
    if @forecast.provisional_cents.positive?
      figures << [ "less provisional sums", "-#{money(@forecast.provisional_cents)}" ]
    end
    figures << [ "Allowance (#{percent(@forecast.contingency_pct)})", "+#{money(@forecast.contingency_cents)}" ]
    figures << [ "Projected total at completion", money(@forecast.projected_cents) ]

    table(figures, width: 300) do
      cells.padding = [ 3, 6 ]
      cells.borders = [ :bottom ]
      cells.border_color = HAIRLINE
      column(0).size = 8
      column(0).text_color = MUTED
      column(1).size = 9
      column(1).font_style = :bold
      column(1).align = :right
      row(-1).size = 12
      row(-1).text_color = NAVY
      row(-1).background_color = "F7F9FC"
    end

    if @result.delayed_rows.any?
      move_down 12
      delta = @result.delta_total_cents
      comparison = [
        [ "Baseline cash", money(@result.baseline_total_cents) ],
        [ "Forecast cash", money(@result.forecast_total_cents) ],
        [ "Change", delta.zero? ? "-" : "#{delta.positive? ? '+' : ''}#{money(delta)}" ],
        [ "Trades moved", @result.delayed_rows.size.to_s ],
        [ "Delays", format_days(@result.delay_days) ]
      ]
      table(comparison, width: 300) do
        cells.padding = [ 3, 6 ]
        cells.borders = [ :bottom ]
        cells.border_color = HAIRLINE
        column(0).size = 8
        column(0).text_color = MUTED
        column(1).size = 9
        column(1).align = :right
      end
    end

    move_down 16
  end

  def monthly_table
    heading("Cash by month")
    running_base = 0
    running_forecast = 0
    rows = @result.months.map do |month|
      base = @result.baseline_by_month[month]
      forecast = @result.forecast_by_month[month]
      running_base += base
      running_forecast += forecast
      delta = forecast - base
      [
        month.strftime("%b %Y"), money(base), money(forecast),
        delta.zero? ? "-" : "#{delta.positive? ? '+' : ''}#{money(delta)}",
        money(running_forecast)
      ]
    end
    rows << [ "Total", money(@result.baseline_total_cents), money(@result.forecast_total_cents),
              delta_total_label, money(running_forecast) ]

    table([ [ "Month", "Baseline", "Forecast", "Change", "Cumulative forecast" ] ] + rows,
          header: true, width: bounds.width) do
      cells.padding = [ 3, 5 ]
      cells.borders = [ :bottom ]
      cells.border_color = HAIRLINE
      cells.size = 8
      row(0).font_style = :bold
      row(0).background_color = "EEF2F7"
      row(0).borders = []
      columns(1..4).align = :right
      row(-1).font_style = :bold
      row(-1).background_color = "F7F9FC"
    end
    move_down 14
  end

  def discipline_table
    heading("Trade structure")
    rows = @project.trade_disciplines.ordered.map do |discipline|
      [ discipline.name, discipline.section.titleize, discipline.trades.count.to_s,
        money(discipline.total_cents) ]
    end
    rows << [ "Total", "", @project.trades.count.to_s, money(@project.total_cents) ]

    table([ [ "Trade discipline", "Section", "Trades", "Baseline value" ] ] + rows,
          header: true, width: bounds.width) do
      cells.padding = [ 3, 5 ]
      cells.borders = [ :bottom ]
      cells.border_color = HAIRLINE
      cells.size = 8
      row(0).font_style = :bold
      row(0).background_color = "EEF2F7"
      row(0).borders = []
      columns(2..3).align = :right
      row(-1).font_style = :bold
    end
    move_down 14
  end

  def delays_list
    heading("Recorded delays")
    rows = @project.delays.ordered_by_start.map do |delay|
      [
        delay.kind_label, delay.label.presence || "-",
        "#{delay.starts_on.strftime('%d %b %y')} - #{delay.finishes_on.strftime('%d %b %y')}",
        format_days(delay.days_lost),
        delay.scope == "project" ? "All trades" : (delay.trade_discipline&.name || "-"),
        delay.method.humanize
      ]
    end

    table([ [ "Kind", "Note", "Window", "Days lost", "Applies to", "Effect" ] ] + rows,
          header: true, width: bounds.width) do
      cells.padding = [ 3, 5 ]
      cells.borders = [ :bottom ]
      cells.border_color = HAIRLINE
      cells.size = 8
      row(0).font_style = :bold
      row(0).background_color = "EEF2F7"
      row(0).borders = []
      column(3).align = :right
    end
  end

  def footer
    number_pages "Page <page> of <total> - #{@project.name} cash flow - " \
                 "generated #{Time.current.strftime('%d %b %Y %H:%M')}",
                 at: [ 0, -18 ], size: 7, color: MUTED, width: bounds.width, align: :center
  end

  def heading(label)
    font_size(8) { text label.upcase, style: :bold, color: TEAL, character_spacing: 0.6 }
    move_down 5
  end

  def money(cents)
    Money.new(cents.to_i, @project.currency.presence || "AUD").format
  end

  def percent(value)
    format("%.1f%%", value.to_f)
  end

  # "5 days" / "2.5 days" in the PDF, where the view helper is not available.
  def format_days(days)
    value = days.to_d
    return "-" if value.zero?

    number = (value % 1).zero? ? value.to_i.to_s : format("%.2f", value).sub(/0+\z/, "")
    "#{number} #{value == 1 ? 'day' : 'days'}"
  end

  def delta_total_label
    delta = @result.delta_total_cents
    return "-" if delta.zero?

    "#{delta.positive? ? '+' : ''}#{money(delta)}"
  end
end

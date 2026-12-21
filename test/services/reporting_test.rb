# frozen_string_literal: true

require "test_helper"
require "stringio"

# The reporting charts and outputs: the monthly cash flow forecast points, its
# Chartkick data and the vector PDF output.
class ReportingChartsTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Reporting job", currency: "AUD")
    @structure = @project.trade_disciplines.find_by!(code: "structure")
    @trade = @structure.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                       finishes_on: Date.new(2027, 3, 31))
    @trade.set_cost!(amount_cents: 300_000_00)
    @cash_flow = @project.cash_flows.create!(name: "Balanced", forecast_stance: "balanced", default: true)
  end

  def chart
    Reporting::ChartRegistry.find("monthly_cash_flow_forecast", @project.reload, cash_flow: @cash_flow)
  end

  test "the monthly cash flow forecast chart has calendar-month points and currency values" do
    c = chart
    assert_equal "Monthly Cash Flow Forecast", c.title
    assert_equal %i[pdf png], c.output_formats
    assert_equal [ "Jan 27", "Feb 27", "Mar 27" ], c.points.map(&:label)
    assert_equal [ 100_000_00, 100_000_00, 100_000_00 ], c.points.map(&:cents)
    assert_equal [ [ "Jan 27", 100_000.0 ], [ "Feb 27", 100_000.0 ], [ "Mar 27", 100_000.0 ] ], c.chartkick_data
    assert_equal %w[pdf png], c.output_definitions.map { |output| output.key.to_s }
  end

  test "the schedule gantt lists baseline and delay-adjusted forecast dates for trades" do
    @project.delays.create!(kind: "weather", starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                            days_lost: 5, scope: "project", method: "shift")

    c = Reporting::ChartRegistry.find("schedule_gantt", @project.reload, cash_flow: @cash_flow)
    assert_equal "Schedule / Gantt", c.title
    assert_equal %i[pdf], c.output_formats
    assert_equal [ "Jan 27", "Feb 27", "Mar 27", "Apr 27" ], c.months.map { |month| month.strftime("%b %y") }

    row = c.rows.sole
    assert_equal @trade, row.trade
    assert_equal Date.new(2027, 1, 4), row.baseline_start
    assert_equal Date.new(2027, 3, 31), row.baseline_finish
    assert row.delayed?
    assert_operator row.forecast_finish, :>, row.baseline_finish

    baseline_bar = c.bar_for(row.baseline_start, row.baseline_finish)
    forecast_bar = c.bar_for(row.forecast_start, row.forecast_finish)
    assert_operator baseline_bar[:width], :>, 0
    assert_operator forecast_bar[:width], :>, 0
    assert_nil c.bar_for(Date.new(2026, 12, 1), Date.new(2026, 12, 31))

    pdf = c.pdf_report.render
    assert pdf.start_with?("%PDF")
    text = PDF::Reader.new(StringIO.new(pdf)).pages.map(&:text).join("\n").gsub(/\s+/, " ")
    assert_includes text, "Schedule / Gantt"
    assert_includes text, "Project: Reporting job"
    assert_includes text, "Timeframe: All months"
    assert_includes text, "Formwork"
    assert_includes text, "Jan 27"
  end

  test "the schedule gantt marks the current month and past months" do
    current = Date.current.beginning_of_month
    @trade.update!(starts_on: current.prev_month(2).beginning_of_month, finishes_on: current.next_month(2).end_of_month)
    c = Reporting::ChartRegistry.find("schedule_gantt", @project.reload, cash_flow: @cash_flow)

    assert c.current_month_in_window?
    assert c.past_months?
    assert c.current_month?(current)
    assert c.past_month?(current.prev_month)
    assert_not c.past_month?(current)
    assert_not c.current_month?(current.next_month)

    pdf = c.pdf_report.render
    text = PDF::Reader.new(StringIO.new(pdf)).pages.map(&:text).join("\n").gsub(/\s+/, " ")
    assert_includes text, "Past months are shaded; the current month is highlighted."
    assert_includes text, current.strftime("%b %y")
  end

  test "the schedule gantt honours the timeframe and clips hidden months" do
    @project.delays.create!(kind: "weather", starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                            days_lost: 5, scope: "project", method: "shift")
    custom = Reporting::Timeframe.from_params({ from: "2027-02", to: "2027-02" })
    c = Reporting::ChartRegistry.find("schedule_gantt", @project.reload, cash_flow: @cash_flow, timeframe: custom)

    assert_equal [ "Feb 27" ], c.months.map { |month| month.strftime("%b %y") }
    assert_equal 1, c.rows.size
    bar = c.bar_for(Date.new(2027, 1, 4), Date.new(2027, 3, 31))
    assert_in_delta 0, bar[:left], 0.001
    assert_in_delta 100, bar[:width], 0.001

    outside = Reporting::Timeframe.from_params({ from: "2028-01", to: "2028-01" })
    c_out = Reporting::ChartRegistry.find("schedule_gantt", @project.reload, cash_flow: @cash_flow, timeframe: outside)
    assert_predicate c_out, :empty?

    pdf = Reporting::PdfGanttReport.new(c_out).render
    text = PDF::Reader.new(StringIO.new(pdf)).pages.map(&:text).join("\n").gsub(/\s+/, " ")
    assert_includes text, "No scheduled trades in this timeframe."
  end

  test "the Cash flow PDF can append the schedule gantt graph with its timeframe" do
    c = Reporting::ChartRegistry.find("schedule_gantt", @project.reload, cash_flow: @cash_flow)
    pdf = CashFlowReport.new(@project, cash_flow: @cash_flow, charts: [ c ]).render
    assert pdf.start_with?("%PDF")
    reader = PDF::Reader.new(StringIO.new(pdf))
    page = reader.pages.find { |p| p.text.include?("Schedule / Gantt") }
    assert page, "expected a Schedule / Gantt page in the report"
    assert_includes page.text.gsub(/\s+/, " "), "Formwork"
  end

  test "the chart PDF is a real A4 landscape document with the chart title, project and month labels" do
    pdf = Reporting::PdfChartReport.new(chart).render
    assert pdf.start_with?("%PDF"), "a real PDF"

    reader = PDF::Reader.new(StringIO.new(pdf))
    assert_equal 1, reader.pages.size
    text = reader.pages.map(&:text).join("\n").gsub(/\s+/, " ")
    assert_includes text, "Monthly Cash Flow Forecast"
    assert_includes text, "Project: Reporting job"
    assert_includes text, "Balanced (Balanced)"
    assert_includes text, "Jan 27"
    assert_includes text, "Feb 27"
    assert_includes text, "Mar 27"
    assert_match(/\$100,000/, text)
  end

  test "timeframe presets and custom ranges filter the chart months" do
    custom = Reporting::Timeframe.from_params({ from: "2027-02", to: "2027-02" })
    c = Reporting::ChartRegistry.find("monthly_cash_flow_forecast", @project.reload, cash_flow: @cash_flow, timeframe: custom)
    assert_equal [ "Feb 27" ], c.points.map(&:label)
    assert_equal "Custom range (Feb 27 - Feb 27)", custom.display_label
    assert_equal({ from: "2027-02", to: "2027-02" }, custom.query_params)

    # From/To given the wrong way round are swapped rather than producing an empty range.
    swapped = Reporting::Timeframe.from_params({ from: "2027-03", to: "2027-02" })
    assert_equal Date.new(2027, 2, 1), swapped.from_month
    assert_equal Date.new(2027, 3, 1), swapped.to_month

    fy = Reporting::Timeframe.from_params({ range: "fy" }, today: Date.new(2027, 2, 15))
    assert_equal Date.new(2026, 7, 1), fy.from_month
    assert_equal Date.new(2027, 6, 1), fy.to_month
    assert_equal "Current financial year (Jul 26 - Jun 27)", fy.display_label

    next12 = Reporting::Timeframe.from_params({ range: "next_12" }, today: Date.new(2027, 2, 15))
    assert_equal Date.new(2027, 2, 1), next12.from_month
    assert_equal Date.new(2028, 1, 1), next12.to_month
    assert_equal "Next 12 months (Feb 27 - Jan 28)", next12.display_label
  end

  test "the PDF header names the selected timeframe" do
    custom = Reporting::Timeframe.from_params({ from: "2027-02", to: "2027-02" })
    c = Reporting::ChartRegistry.find("monthly_cash_flow_forecast", @project.reload, cash_flow: @cash_flow, timeframe: custom)
    pdf = Reporting::PdfChartReport.new(c).render
    text = PDF::Reader.new(StringIO.new(pdf)).pages.map(&:text).join("\n").gsub(/\s+/, " ")
    assert_includes text, "Timeframe: Custom range (Feb 27 - Feb 27)"
  end

  test "the Cash flow PDF report can append the current graph with its timeframe" do
    custom = Reporting::Timeframe.from_params({ from: "2027-02", to: "2027-03" })
    c = Reporting::ChartRegistry.find("monthly_cash_flow_forecast", @project.reload, cash_flow: @cash_flow, timeframe: custom)

    pdf = CashFlowReport.new(@project, cash_flow: @cash_flow, charts: [ c ]).render
    assert pdf.start_with?("%PDF")
    reader = PDF::Reader.new(StringIO.new(pdf))
    assert_operator reader.pages.size, :>=, 2

    all_text = reader.pages.map(&:text).join("\n").gsub(/\s+/, " ")
    assert_includes all_text, "FRM-013 PM Report"
    chart_page = reader.pages.find { |page| page.text.include?("Monthly Cash Flow Forecast") }
    assert chart_page, "expected a Monthly Cash Flow Forecast page in the report"
    chart_text = chart_page.text.gsub(/\s+/, " ")
    assert_includes chart_text, "Timeframe: Custom range (Feb 27 - Mar 27)"
    assert_includes chart_text, "Feb 27"
    assert_includes chart_text, "Mar 27"
    assert_not_includes chart_text, "Jan 27"
  end

  test "the Cash flow PDF report has no graph page unless one is requested" do
    pdf = CashFlowReport.new(@project.reload, cash_flow: @cash_flow).render
    text = PDF::Reader.new(StringIO.new(pdf)).pages.map(&:text).join("\n")
    assert_not_includes text, "Monthly Cash Flow Forecast"
  end

  test "charts and the report reuse a supplied forecast result" do
    result = CashFlowForecast.new(@project.reload).call
    CashFlowForecast.stub(:new, ->(*) { raise "forecast should not be recomputed" }) do
      c = Reporting::ChartRegistry.find("monthly_cash_flow_forecast", @project, cash_flow: @cash_flow, result: result)
      assert_equal [ 100_000_00, 100_000_00, 100_000_00 ], c.points.map(&:cents)

      pdf = Reporting::PdfChartReport.new(c).render
      assert pdf.start_with?("%PDF")

      report = CashFlowReport.new(@project, cash_flow: @cash_flow, charts: [ c ], result: result)
      assert report.render.start_with?("%PDF")
    end
  end

  test "an empty project still produces a readable graph PDF" do
    empty = Project.create!(organization: organizations(:acme), name: "Empty report job", currency: "AUD")
    c = Reporting::ChartRegistry.find("monthly_cash_flow_forecast", empty)
    assert_predicate c, :empty?

    pdf = Reporting::PdfChartReport.new(c).render
    text = PDF::Reader.new(StringIO.new(pdf)).pages.map(&:text).join("\n").gsub(/\s+/, " ")
    assert_includes text, "No cash flow data yet."
  end
end

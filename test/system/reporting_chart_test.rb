# frozen_string_literal: true

require "application_system_test_case"

# The Reporting graph renders with Chartkick/Chart.js in the browser and the PNG
# output downloads the rendered chart image.
class ReportingChartTest < ApplicationSystemTestCase
  setup do
    @admin = users(:admin_user)
    @project = organizations(:acme).projects.create!(name: "Chart job #{SecureRandom.hex(3)}", currency: "AUD")
    @trade = @project.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "Formwork", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 3, 31)
    )
    @trade.set_cost!(amount_cents: 300_000_00)
    @cash_flow = @project.cash_flows.create!(name: "Balanced", forecast_stance: "balanced", default: true)
  end

  teardown do
    @project&.destroy
  end

  def chart_id
    "reporting-chart-monthly-cash-flow-forecast"
  end

  def chart_ready_script
    "Boolean(window.Chartkick && window.Chartkick.charts[#{chart_id.to_json}] && " \
      "window.Chartkick.charts[#{chart_id.to_json}].getChartObject())"
  end

  def wait_for_chart
    60.times do
      break if page.evaluate_script(chart_ready_script)
      sleep 0.05
    end
    assert page.evaluate_script(chart_ready_script), "expected the chart to be rendered"
    assert_selector "##{chart_id} canvas", visible: true, wait: 5
  end

  def wait_for_chart_labels(expected)
    60.times do
      labels = page.evaluate_script(<<~JS)
        (() => {
          const chart = window.Chartkick?.charts?.[#{chart_id.to_json}]
          return chart ? chart.getChartObject().data.labels : null
        })()
      JS
      return labels if labels == expected
      sleep 0.05
    end
    flunk "chart labels never became #{expected.inspect}"
  end

  test "the timeframe preset updates the chart in place through its Turbo Frame" do
    sign_in_as @admin
    visit reporting_report_project_path(@project, "monthly_cash_flow_forecast")
    wait_for_chart

    # Make the project span more than 12 months so the next-12 preset changes the points.
    wide = @project.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "Wide trade", starts_on: Date.current.prev_month(18).beginning_of_month,
      finishes_on: Date.current.next_month(18).end_of_month
    )
    wide.set_cost!(amount_cents: 180_000_00)
    visit reporting_report_project_path(@project, "monthly_cash_flow_forecast")
    wait_for_chart
    chart_id = "reporting-chart-monthly-cash-flow-forecast"
    page.execute_script("window.__reportingMarker = 'kept'")
    all_labels = page.evaluate_script("window.Chartkick.charts[#{chart_id.to_json}].getChartObject().data.labels")
    assert_operator all_labels.length, :>, 12
    before_image = page.evaluate_script("document.querySelector('##{chart_id} canvas').toDataURL()")

    click_link "Next 12 months"
    assert_selector "#reporting-timeframe [data-timeframe-preset='next_12'].app-button--primary", text: "Next 12 months", wait: 5
    next_12 = (0..11).map { |offset| (Date.current.beginning_of_month >> offset).strftime("%b %y") }
    labels = wait_for_chart_labels(next_12)
    assert_equal 12, labels.length
    assert_equal "kept", page.evaluate_script("window.__reportingMarker"),
                 "the timeframe change should update the graphs frame in place, not reload the page"
    assert_current_path reporting_report_project_path(@project, "monthly_cash_flow_forecast", range: "next_12")
    sleep 0.2
    after_image = page.evaluate_script("document.querySelector('##{chart_id} canvas').toDataURL()")
    refute_equal before_image, after_image, "the rendered chart should be redrawn for the new timeframe"
  end

  test "the timeframe toolbar keeps its layout when the timeframe changes" do
    sign_in_as @admin
    visit reporting_report_project_path(@project, "monthly_cash_flow_forecast")
    wait_for_chart
    before_toolbar = page.evaluate_script("document.querySelector('#reporting-timeframe').getBoundingClientRect().toJSON()")
    before_controls = page.evaluate_script(
      "document.querySelector('[data-reporting-timeframe-controls]').getBoundingClientRect().toJSON()"
    )

    click_link "Next 12 months"
    assert_selector "#reporting-timeframe [data-timeframe-preset='next_12'].app-button--primary", text: "Next 12 months", wait: 5
    assert_equal before_toolbar["height"], page.evaluate_script(
      "document.querySelector('#reporting-timeframe').getBoundingClientRect().height"
    ), "the timeframe card should keep the same height"
    assert_equal before_controls["x"], page.evaluate_script(
      "document.querySelector('[data-reporting-timeframe-controls]').getBoundingClientRect().x"
    ), "the controls should stay in the same position"
    assert_equal before_controls["y"], page.evaluate_script(
      "document.querySelector('[data-reporting-timeframe-controls]').getBoundingClientRect().y"
    ), "the controls should stay in the same row"

    click_link "All months"
    assert_selector "#reporting-timeframe [data-timeframe-preset='all'].app-button--primary", text: "All months", wait: 5
    assert_equal before_toolbar["height"], page.evaluate_script(
      "document.querySelector('#reporting-timeframe').getBoundingClientRect().height"
    ), "the timeframe card should keep the same height back on All months"
    assert_equal before_controls["x"], page.evaluate_script(
      "document.querySelector('[data-reporting-timeframe-controls]').getBoundingClientRect().x"
    )
  end

  test "a custom From/To month range updates the chart in place" do
    sign_in_as @admin
    visit reporting_report_project_path(@project, "monthly_cash_flow_forecast")
    wait_for_chart
    chart_id = "reporting-chart-monthly-cash-flow-forecast"
    page.execute_script("window.__reportingMarker = 'kept'")

    page.execute_script(<<~JS)
      document.querySelector("#from").value = "2027-02"
      document.querySelector("#to").value = "2027-03"
    JS
    click_button "Apply"
    assert_selector "#reporting-timeframe", text: /Custom range \(Feb 27 - Mar 27\)/, wait: 5

    assert_equal "kept", page.evaluate_script("window.__reportingMarker"),
                 "the custom range form should update the graphs frame in place"
    assert_current_path reporting_report_project_path(@project, "monthly_cash_flow_forecast", from: "2027-02", to: "2027-03")
    assert_equal [ "Feb 27", "Mar 27" ], wait_for_chart_labels([ "Feb 27", "Mar 27" ])
  end

  test "trade links in the Gantt report open the trade page outside the graph frame" do
    sign_in_as @admin
    visit reporting_report_project_path(@project, "schedule_gantt")

    click_link "Formwork"
    assert_current_path project_trade_path(@project, @trade)
    assert_no_text "Content missing"
    assert_selector "h1", text: /Formwork/
  end

  test "the Schedule / Gantt chart renders on its report page" do
    sign_in_as @admin
    visit reporting_report_project_path(@project, "schedule_gantt")

    assert_selector "#graph-schedule-gantt h2", text: /Schedule \/ Gantt/i
    assert_selector "#graph-schedule-gantt a", text: "Formwork"
    assert_selector "#graph-schedule-gantt", text: /Baseline/
    assert_selector "#graph-schedule-gantt", text: /Forecast \(delays applied\)/
    href = find("#graph-schedule-gantt a", text: "Download PDF")["href"]
    assert_includes href, "/reporting/charts/schedule_gantt/pdf"
  end

  test "the Gantt chart zooms out to reveal more months and fits the whole timeframe in view" do
    wide = @project.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "Wide trade", starts_on: Date.new(2027, 1, 1), finishes_on: Date.new(2028, 12, 31)
    )
    wide.set_cost!(amount_cents: 240_000_00)
    sign_in_as @admin
    visit reporting_report_project_path(@project, "schedule_gantt")

    assert_selector "[data-gantt-zoom-target='label']", text: "100%"
    writing_mode = page.evaluate_script(
      "getComputedStyle(document.querySelector(\"[data-gantt-month-label='Jan 27']\")).writingMode"
    )
    assert_includes writing_mode, "vertical"
    assert page.evaluate_script(<<~JS), "the full 24-month timeframe should start wider than the card"
      (() => {
        const scroll = document.querySelector("[data-gantt-zoom-target='scroll']")
        return scroll.scrollWidth > scroll.clientWidth
      })()
    JS

    initial_width = page.evaluate_script(
      "document.querySelector(\"[data-gantt-zoom-target='track']\").style.minWidth"
    )
    find("button[aria-label='Zoom out']").click
    assert_selector "[data-gantt-zoom-target='label']", text: "68%"
    zoomed_width = page.evaluate_script(
      "document.querySelector(\"[data-gantt-zoom-target='track']\").style.minWidth"
    )
    assert_operator zoomed_width.to_i, :<, initial_width.to_i

    find("button[aria-label='Zoom in']").click
    assert_selector "[data-gantt-zoom-target='label']", text: "100%"

    click_button "Fit"
    assert_selector "[data-gantt-zoom-target='label']", text: "Fit"
    assert page.evaluate_script(<<~JS), "the month labels should remain fully visible once fitted"
      (() => {
        const label = document.querySelector("[data-gantt-month-label='Jan 27']")
        return label.scrollWidth <= label.clientWidth + 1 && label.scrollHeight <= label.clientHeight + 1
      })()
    JS
    assert page.evaluate_script(<<~JS), "Fit should make all months visible without horizontal scrolling"
      (() => {
        const scroll = document.querySelector("[data-gantt-zoom-target='scroll']")
        return scroll.scrollWidth <= scroll.clientWidth + 1
      })()
    JS
  end

  test "the Monthly Cash Flow Forecast graph renders and Download PNG exports the chart" do
    sign_in_as @admin
    visit reporting_report_project_path(@project, "monthly_cash_flow_forecast")

    assert_selector "#graph-monthly-cash-flow-forecast h2", text: /Monthly Cash Flow Forecast/i
    assert_selector "#reporting-chart-monthly-cash-flow-forecast canvas", visible: true, wait: 5
    chart_id = "reporting-chart-monthly-cash-flow-forecast"
    assert page.evaluate_script("Boolean(window.Chartkick && window.Chartkick.charts[#{chart_id.to_json}])"),
           "Chartkick should have registered the chart"
    chart_state = page.evaluate_script(<<~JS)
      (() => {
        const chart = window.Chartkick.charts[#{chart_id.to_json}].getChartObject()
        return { labels: chart.data.labels, values: chart.data.datasets[0].data, xType: chart.options.scales.x.type }
      })()
    JS
    assert_equal [ "Jan 27", "Feb 27", "Mar 27" ], chart_state["labels"]
    assert_equal [ 100_000.0, 100_000.0, 100_000.0 ], chart_state["values"]
    assert_equal "category", chart_state["xType"], "calendar months are a discrete category axis, not dates"

    # Intercept the synthetic download link so the test can inspect the PNG data URL
    # without touching the browser's download directory.
    page.execute_script(<<~JS)
      window.HTMLAnchorElement.prototype.click = function() {
        window.__reportingDownload = { href: this.href, download: this.download }
      }
    JS

    click_button "Download PNG"
    download = page.evaluate_script("window.__reportingDownload")
    assert download, "expected the PNG download link to be clicked"
    assert_match(/\Adata:image\/png;base64,/, download["href"])
    assert_operator download["href"].length, :>, 1_000, "the exported PNG should have image content"
    assert_equal "#{@project.name.parameterize}-monthly-cash-flow-forecast.png", download["download"]
  end
end

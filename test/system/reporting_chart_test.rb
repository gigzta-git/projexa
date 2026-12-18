# frozen_string_literal: true

require "application_system_test_case"

# The Reporting graph renders with Chartkick/Chart.js in the browser and the PNG
# output downloads the rendered chart image.
class ReportingChartTest < ApplicationSystemTestCase
  setup do
    @admin = users(:admin_user)
    @project = organizations(:acme).projects.create!(name: "Chart job #{SecureRandom.hex(3)}", currency: "AUD")
    trade = @project.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "Formwork", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 3, 31)
    )
    trade.set_cost!(amount_cents: 300_000_00)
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
    visit reporting_project_path(@project)
    wait_for_chart

    # Make the project span more than 12 months so the next-12 preset changes the points.
    wide = @project.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "Wide trade", starts_on: Date.current.prev_month(18).beginning_of_month,
      finishes_on: Date.current.next_month(18).end_of_month
    )
    wide.set_cost!(amount_cents: 180_000_00)
    visit reporting_project_path(@project)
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
    assert_current_path reporting_project_path(@project, range: "next_12")
    sleep 0.2
    after_image = page.evaluate_script("document.querySelector('##{chart_id} canvas').toDataURL()")
    refute_equal before_image, after_image, "the rendered chart should be redrawn for the new timeframe"
  end

  test "the timeframe toolbar keeps its layout when the timeframe changes" do
    sign_in_as @admin
    visit reporting_project_path(@project)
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

  test "the Report option adds the current graph and timeframe to the Open Cash flow PDF link" do
    sign_in_as @admin
    visit reporting_project_path(@project)
    wait_for_chart

    find("#reports input[value='monthly_cash_flow_forecast']").check
    href = find("#reports a", text: "Open Cash flow PDF")["href"]
    pairs = URI.decode_www_form(URI(href).query)
    assert_includes pairs, [ "charts[]", "monthly_cash_flow_forecast" ]

    click_link "Next 12 months"
    assert_selector "#reporting-timeframe [data-timeframe-preset='next_12'].app-button--primary", text: "Next 12 months", wait: 5
    deadline = Time.now + 2
    pairs = []
    loop do
      href = find("#reports a", text: "Open Cash flow PDF")["href"]
      pairs = URI.decode_www_form(URI(href).query)
      break if pairs.include?([ "range", "next_12" ])
      break if Time.now > deadline
      sleep 0.05
    end
    assert_includes pairs, [ "charts[]", "monthly_cash_flow_forecast" ]
    assert_includes pairs, [ "range", "next_12" ]

    click_link "All months"
    assert_selector "#reporting-timeframe [data-timeframe-preset='all'].app-button--primary", text: "All months", wait: 5
    sleep 0.1
    href = find("#reports a", text: "Open Cash flow PDF")["href"]
    pairs = URI.decode_www_form(URI(href).query)
    assert_includes pairs, [ "charts[]", "monthly_cash_flow_forecast" ]
    refute_includes pairs.map(&:first), "range"
  end

  test "a custom From/To month range updates the chart in place" do
    sign_in_as @admin
    visit reporting_project_path(@project)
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
    assert_current_path reporting_project_path(@project, from: "2027-02", to: "2027-03")
    assert_equal [ "Feb 27", "Mar 27" ], wait_for_chart_labels([ "Feb 27", "Mar 27" ])
  end

  test "the Monthly Cash Flow Forecast graph renders and Download PNG exports the chart" do
    sign_in_as @admin
    visit reporting_project_path(@project)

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

# frozen_string_literal: true

require "test_helper"
require "stringio"

# Project Reporting: the shared project menu's Reporting dropdown links to each
# HTML report page (cash flow, Monthly Cash Flow Forecast, Schedule / Gantt), and
# every report page offers its PDF output.
class ReportingTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    @project = @org.projects.create!(name: "Reporting job #{SecureRandom.hex(3)}", currency: "AUD")
    @structure = @project.trade_disciplines.find_by!(code: "structure")
    @trade = @structure.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                       finishes_on: Date.new(2027, 3, 31))
    @trade.set_cost!(amount_cents: 300_000_00)
    @flow = @project.cash_flows.create!(name: "Balanced", forecast_stance: "balanced", default: true)
  end

  def pdf_text(body)
    PDF::Reader.new(StringIO.new(body)).pages.map(&:text).join("\n").gsub(/\s+/, " ")
  end

  test "the Monthly Cash Flow Forecast report page shows the graph with its outputs and timeframe" do
    sign_in_as @admin

    get reporting_report_project_path(@project, "monthly_cash_flow_forecast")
    assert_response :success

    assert_select "h1", text: "Monthly Cash Flow Forecast"
    assert_select "[data-project-menu] button[aria-label='Reports menu']", text: "Reporting"
    assert_select "[data-project-menu] #project-reporting-menu a[role='menuitem']", count: 3
    assert_select "[data-project-menu] #project-reporting-menu a", text: "Reporting overview", count: 0

    assert_select "[data-reporting-chart='monthly_cash_flow_forecast']"
    assert_select "#graph-monthly-cash-flow-forecast h2", text: "Monthly Cash Flow Forecast"
    assert_select "[data-reporting-chart] div[role='img'][aria-label=?]",
                  "Monthly Cash Flow Forecast: All months"
    assert_select "[data-reporting-chart='monthly_cash_flow_forecast'] a[href=?][data-turbo-frame='_top']",
                  reporting_output_project_path(@project, chart_key: "monthly_cash_flow_forecast", output: "pdf"),
                  text: "Download PDF"
    assert_select "[data-reporting-chart='monthly_cash_flow_forecast'] button[data-reporting-output='png']",
                  text: "Download PNG"
    assert_select "[data-reporting-chart='monthly_cash_flow_forecast'][data-controller='reporting-chart']" \
                  "[data-reporting-chart-chart-id-value=?]", "reporting-chart-monthly-cash-flow-forecast"
    assert_select "[data-reporting-chart='monthly_cash_flow_forecast'][data-reporting-chart-filename-value=?]",
                  "#{@project.name.parameterize}-monthly-cash-flow-forecast.png"
    assert_select "#reporting-timeframe [data-timeframe-preset='all'].app-button--primary", text: "All months"
    assert_select "#reporting-timeframe a[data-timeframe-preset='fy']", text: "Current financial year"
    assert_select "#reporting-timeframe a[data-timeframe-preset='next_12']", text: "Next 12 months"
    assert_select "#reporting-timeframe form input[name='from'][type='month']"
    assert_select "#reporting-timeframe form input[name='to'][type='month']"

    # The chart data attribute carries calendar-month labels and forecast values.
    data = JSON.parse(css_select("[data-reporting-chart]").first["data-reporting-chart-data-value"])
    assert_equal [ [ "Jan 27", 100_000.0 ], [ "Feb 27", 100_000.0 ], [ "Mar 27", 100_000.0 ] ], data
  end

  test "the Schedule / Gantt report highlights the current month and shades past months" do
    sign_in_as @admin
    current = Date.current.beginning_of_month
    @trade.update!(starts_on: current.prev_month(2).beginning_of_month, finishes_on: current.next_month(2).end_of_month)

    get reporting_report_project_path(@project, "schedule_gantt")
    assert_response :success

    assert_select "[data-gantt-month][data-current-month='true'][aria-current='date']", count: 1
    assert_select "[data-gantt-month][data-current-month='true']", text: current.strftime("%b %y")
    assert_select "[data-gantt-month][data-past-month='true']", minimum: 1
    assert_select "#graph-schedule-gantt", text: /Past/
    assert_select "#graph-schedule-gantt", text: /Current month \(#{Regexp.escape(current.strftime('%b %y'))}\)/
  end

  test "the Schedule / Gantt report page shows the gantt and its PDF download" do
    sign_in_as @admin

    get reporting_report_project_path(@project, "schedule_gantt")
    assert_response :success

    assert_select "h1", text: "Schedule / Gantt"
    assert_select "#graph-schedule-gantt h2", text: "Schedule / Gantt"
    assert_select "#graph-schedule-gantt a[href=?]",
                  reporting_output_project_path(@project, chart_key: "schedule_gantt", output: "pdf"),
                  text: "Download PDF"
    assert_select "#graph-schedule-gantt a[href=?][data-turbo-frame='_top']",
                  project_trade_path(@project, @trade), text: /Formwork/
    assert_select "#graph-schedule-gantt a[data-reporting-output='pdf'][data-turbo-frame='_top']"
    assert_select "#graph-schedule-gantt", text: /Baseline/
    assert_select "#graph-schedule-gantt", text: /Forecast \(delays applied\)/
    assert_select "[data-reporting-report-page='schedule_gantt'] a[data-reporting-output='pdf'][href=?]",
                  reporting_output_project_path(@project, chart_key: "schedule_gantt", output: :pdf),
                  text: "Download PDF"
    assert_select "[data-controller='gantt-zoom'][data-gantt-zoom-months-value='3']"
    assert_select "button[aria-label='Zoom out']"
    assert_select "button[aria-label='Zoom in']"
    assert_select "button[data-gantt-zoom-target='fit']", text: "Fit"
    assert_select "[data-gantt-zoom-target='label']", text: "100%"
    assert_select "[data-gantt-month-label='Jan 27']", minimum: 1
    assert_select "[data-gantt-month-label='Jan 27']", text: "Jan 27"
  end

  test "a custom From/To month range filters the graph and its PDF output" do
    sign_in_as @admin

    get reporting_report_project_path(@project, "monthly_cash_flow_forecast", from: "2027-02", to: "2027-03")
    assert_response :success

    assert_match(/Custom range \(Feb 27 - Mar 27\)/, css_select("#reporting-timeframe").first.text)
    assert_select "[data-reporting-chart] div[role='img'][aria-label=?]",
                  "Monthly Cash Flow Forecast: Custom range (Feb 27 - Mar 27)"
    assert_select "#reporting-timeframe input[name='from'][value='2027-02']"
    assert_select "#reporting-timeframe input[name='to'][value='2027-03']"
    data = JSON.parse(css_select("[data-reporting-chart]").first["data-reporting-chart-data-value"])
    assert_equal [ [ "Feb 27", 100_000.0 ], [ "Mar 27", 100_000.0 ] ], data
    pdf_link = css_select("[data-reporting-chart] a[data-reporting-output='pdf']").first
    assert_includes pdf_link["href"], "from=2027-02"
    assert_includes pdf_link["href"], "to=2027-03"

    get pdf_link["href"]
    assert_response :success
    assert_equal "application/pdf", response.media_type
    text = pdf_text(response.body)
    assert_includes text, "Timeframe: Custom range (Feb 27 - Mar 27)"
    assert_includes text, "Feb 27"
    assert_includes text, "Mar 27"
    assert_not_includes text, "Jan 27"
  end

  test "the Current financial year preset selects that July-June range" do
    sign_in_as @admin

    get reporting_report_project_path(@project, "monthly_cash_flow_forecast", range: "fy")
    assert_response :success

    assert_select "#reporting-timeframe [data-timeframe-preset='fy'].app-button--primary", text: "Current financial year"
    assert_match(/Current financial year \(Jul \d\d - Jun \d\d\)/, css_select("#reporting-timeframe").first.text)
    fy_end = Date.current.month >= 7 ? Date.current.year + 1 : Date.current.year
    assert_select "#reporting-timeframe input[name='from'][value=?]", "#{fy_end - 1}-07"
    assert_select "#reporting-timeframe input[name='to'][value=?]", "#{fy_end}-06"
  end

  test "the graph PDF output downloads a real PDF with the chart title, project and months" do
    sign_in_as @admin

    get reporting_output_project_path(@project, chart_key: "schedule_gantt", output: "pdf")
    assert_response :success
    assert_equal "application/pdf", response.media_type
    assert_match(/schedule-gantt\.pdf/, response.headers["Content-Disposition"])
    gantt_text = pdf_text(response.body)
    assert_includes gantt_text, "Schedule / Gantt"
    assert_includes gantt_text, "Formwork"
    assert_includes gantt_text, "Jan 27"

    get reporting_output_project_path(@project, chart_key: "monthly_cash_flow_forecast", output: "pdf")
    assert_response :success
    assert_equal "application/pdf", response.media_type
    assert_match(/attachment/i, response.headers["Content-Disposition"])
    assert_match(/monthly-cash-flow-forecast\.pdf/, response.headers["Content-Disposition"])
    assert response.body.start_with?("%PDF"), "a real PDF"

    text = pdf_text(response.body)
    assert_includes text, "Monthly Cash Flow Forecast"
    assert_includes text, "Project: #{@project.name}"
    assert_includes text, "Jan 27"
    assert_includes text, "Mar 27"
  end

  test "the Cash flow PDF can include the requested graph and timeframe" do
    sign_in_as @admin

    get "#{document_project_cash_flow_path(@project, @flow, format: :pdf)}" \
        "?charts%5B%5D=monthly_cash_flow_forecast&from=2027-02&to=2027-03"
    assert_response :success
    assert_equal "application/pdf", response.media_type
    assert response.body.start_with?("%PDF"), "a real PDF"

    reader = PDF::Reader.new(StringIO.new(response.body))
    chart_page = reader.pages.find { |page| page.text.include?("Monthly Cash Flow Forecast") }
    assert chart_page, "expected the graph page in the Cash flow PDF report"
    chart_text = chart_page.text.gsub(/\s+/, " ")
    assert_includes chart_text, "Timeframe: Custom range (Feb 27 - Mar 27)"
    assert_includes chart_text, "Feb 27"
    assert_includes chart_text, "Mar 27"
    assert_not_includes chart_text, "Jan 27"
  end

  test "an unknown chart key in the Cash flow PDF request is ignored" do
    sign_in_as @admin

    get "#{document_project_cash_flow_path(@project, @flow, format: :pdf)}?charts%5B%5D=not_a_chart"
    assert_response :success
    assert_equal "application/pdf", response.media_type
    text = PDF::Reader.new(StringIO.new(response.body)).pages.map(&:text).join("\n")
    assert_not_includes text, "Monthly Cash Flow Forecast"
  end

  test "the Cash flow report has an HTML version with a PDF download" do
    sign_in_as @admin

    get reporting_report_project_path(@project, "cash_flow")
    assert_response :success
    assert_select "h1", text: "Cash flow report"
    assert_select "[data-cash-flow-report]"
    assert_select "[data-reporting-report-page='cash_flow'] a[data-reporting-output='pdf'][href=?]",
                  document_project_cash_flow_path(@project, @flow, format: :pdf), text: "Download PDF"
    [
      "FRM-013 PM Report — Section 4: Cashflow Management",
      "Project details",
      "Cashflow forecast summary",
      "Current month progress claim",
      "Net cash position",
      "General comments on cashflow",
      "Cashflow forecast",
      "Appendix — basis and supporting detail",
      "Structure"
    ].each do |text|
      assert_select "[data-cash-flow-report]", text: /#{Regexp.escape(text)}/
    end
    assert_select "[data-cash-flow-report]", text: /No payment certificate has been imported/
    assert_select "[data-cash-flow-report]", text: /No additions or variations recorded/
    assert_select "[data-cash-flow-report]", text: /not recorded in CashPlaner/
    assert_select "[data-cash-flow-report]", text: /Generated by CashPlaner/
  end

  test "the Cash flow report HTML includes payment certificates and variations" do
    sign_in_as @admin
    @project.project_variations.create!(description: "Extra facade glazing", amount_cents: 30_000_00,
                                        starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                                        effect: "extend_pc")
    @project.payment_certificates.create!(
      number: 11, date_issued: Date.new(2027, 1, 10), reference_date: Date.new(2026, 12, 31),
      payment_due_on: Date.new(2027, 1, 21), claimed_cents: 31_000_00, assessed_cents: 30_000_00,
      previously_certified_cents: 60_000_00, assessed_to_date_cents: 90_000_00,
      contract_works_cents: 300_000_00, variations_cents: 0, contract_total_cents: 300_000_00,
      reasons: [ { "description" => "Pre-cast", "amount_cents" => -1_000_00, "reason" => "Unfixed materials not payable" } ],
      confirmed_at: Time.current
    )

    get reporting_report_project_path(@project, "cash_flow")
    assert_response :success
    assert_select "[data-cash-flow-report]", text: /Payment Schedule No\. 11 confirmed/
    assert_select "[data-cash-flow-report]", text: /Pre-cast: -\$1,000\.00 - Unfixed materials not payable/
    assert_select "[data-cash-flow-report]", text: /Extra facade glazing/
    assert_select "[data-cash-flow-report]", text: /Payment certificates applied/
    assert_select "[data-cash-flow-report]", text: /Nov 2026/
  end

  test "the graph reports have HTML pages with timeframe controls and a PDF download" do
    sign_in_as @admin

    get reporting_report_project_path(@project, "monthly_cash_flow_forecast")
    assert_response :success
    assert_select "h1", text: "Monthly Cash Flow Forecast"
    assert_select "#reporting-timeframe [data-timeframe-preset='all'].app-button--primary", text: "All months"
    assert_select "#graph-monthly-cash-flow-forecast"
    assert_select "[data-reporting-report-page='monthly_cash_flow_forecast'] a[data-reporting-output='pdf'][href=?]",
                  reporting_output_project_path(@project, chart_key: "monthly_cash_flow_forecast", output: :pdf),
                  text: "Download PDF"
    assert_select "[data-reporting-chart='monthly_cash_flow_forecast'] a[data-reporting-output='pdf'][href=?]",
                  reporting_output_project_path(@project, chart_key: "monthly_cash_flow_forecast", output: :pdf),
                  text: "Download PDF"

    get reporting_report_project_path(@project, "monthly_cash_flow_forecast", from: "2027-02", to: "2027-03")
    assert_response :success
    assert_select "#reporting-timeframe input[name='from'][value='2027-02']"
    assert_select "#reporting-timeframe input[name='to'][value='2027-03']"
    assert_select "[data-reporting-report-page='monthly_cash_flow_forecast'] a[data-reporting-output='pdf'][href=?]",
                  reporting_output_project_path(@project, chart_key: "monthly_cash_flow_forecast", output: :pdf,
                                                                                          from: "2027-02", to: "2027-03"),
                  text: "Download PDF"

    get reporting_report_project_path(@project, "schedule_gantt")
    assert_response :success
    assert_select "h1", text: "Schedule / Gantt"
    assert_select "#graph-schedule-gantt", text: /Formwork/
    assert_select "[data-reporting-report-page='schedule_gantt'] a[data-reporting-output='pdf'][href=?]",
                  reporting_output_project_path(@project, chart_key: "schedule_gantt", output: :pdf),
                  text: "Download PDF"

    get reporting_report_project_path(@project, "nope")
    assert_response :not_found
  end

  test "a project with no cash flow still has the graph report pages and a Cash flow report note" do
    sign_in_as @admin
    @project.cash_flows.delete_all

    get reporting_report_project_path(@project, "cash_flow")
    assert_response :success
    assert_select "[data-cash-flow-report]", count: 0
    assert_select "[data-reporting-report-page='cash_flow']", text: /No cash flow yet/
    assert_select "[data-reporting-report-page='cash_flow'] a[data-reporting-output='pdf']", count: 0

    get reporting_report_project_path(@project, "schedule_gantt")
    assert_response :success
    assert_select "h1", text: "Schedule / Gantt"
  end

  test "unknown charts and outputs are not found" do
    sign_in_as @admin

    get reporting_output_project_path(@project, chart_key: "nope", output: "pdf")
    assert_response :not_found

    get reporting_output_project_path(@project, chart_key: "monthly_cash_flow_forecast", output: "csv")
    assert_response :not_found

    # PNG is a browser-side output; the server route does not serve it.
    get reporting_output_project_path(@project, chart_key: "monthly_cash_flow_forecast", output: "png")
    assert_response :not_found
  end

  test "clients can open each report page and download its PDF" do
    client = @org.users.create!(username: "reporting_client", email: "reporting_client@example.com",
                                password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :client)
    client.project_memberships.create!(project: @project)
    @flow.cash_flow_shares.create!(user: client)
    sign_in_as client

    get reporting_report_project_path(@project, "monthly_cash_flow_forecast")
    assert_response :success
    assert_select "[data-reporting-chart='monthly_cash_flow_forecast'] a[href=?]",
                  reporting_output_project_path(@project, chart_key: "monthly_cash_flow_forecast", output: "pdf")

    get reporting_report_project_path(@project, "cash_flow")
    assert_response :success
    assert_select "[data-cash-flow-report]"
    assert_select "[data-reporting-report-page='cash_flow'] a[data-reporting-output='pdf']"

    get reporting_report_project_path(@project, "schedule_gantt")
    assert_response :success
    assert_select "#graph-schedule-gantt"

    get document_project_cash_flow_path(@project, @flow, format: :pdf)
    assert_response :success
    assert_equal "application/pdf", response.media_type

    get reporting_output_project_path(@project, chart_key: "monthly_cash_flow_forecast", output: "pdf")
    assert_response :success
    assert_equal "application/pdf", response.media_type
  end
end

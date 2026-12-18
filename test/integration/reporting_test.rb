# frozen_string_literal: true

require "test_helper"
require "stringio"

# The project Reporting section: the shared project menu carries Reporting (in
# place of the old Cash flow PDF button), the page lists the Cash flow PDF and the
# Monthly Cash Flow Forecast graph, and the graph can output a PDF or PNG.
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

  test "Reporting lists the Cash flow PDF and the Monthly Cash Flow Forecast graph with its outputs" do
    sign_in_as @admin

    get reporting_project_path(@project)
    assert_response :success

    assert_select "h1", text: "Reporting"
    assert_select "[data-project-menu] a[href=?]", reporting_project_path(@project), text: "Reporting"
    assert_select "#reports h2", text: "Reports"
    assert_select "#reports a[href=?]", document_project_cash_flow_path(@project, @flow, format: :pdf),
                  text: "Open Cash flow PDF"
    assert_select "#reports input[type='checkbox'][value='monthly_cash_flow_forecast']"
    assert_select "#reports label", text: /Include Monthly Cash Flow Forecast graph \(current timeframe\)/
    assert_select "#reports[data-controller='reporting-pdf']"

    assert_select "#graphs [data-reporting-chart='monthly_cash_flow_forecast']"
    assert_select "#graph-monthly-cash-flow-forecast h2", text: "Monthly Cash Flow Forecast"
    assert_select "[data-reporting-chart] div[role='img'][aria-label=?]",
                  "Monthly Cash Flow Forecast: All months"
    assert_select "[data-reporting-chart='monthly_cash_flow_forecast'] a[href=?]",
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

  test "a custom From/To month range filters the graph and its PDF output" do
    sign_in_as @admin

    get reporting_project_path(@project, from: "2027-02", to: "2027-03")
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

    get reporting_project_path(@project, range: "fy")
    assert_response :success

    assert_select "#reporting-timeframe [data-timeframe-preset='fy'].app-button--primary", text: "Current financial year"
    assert_match(/Current financial year \(Jul \d\d - Jun \d\d\)/, css_select("#reporting-timeframe").first.text)
    fy_end = Date.current.month >= 7 ? Date.current.year + 1 : Date.current.year
    assert_select "#reporting-timeframe input[name='from'][value=?]", "#{fy_end - 1}-07"
    assert_select "#reporting-timeframe input[name='to'][value=?]", "#{fy_end}-06"
  end

  test "the graph PDF output downloads a real PDF with the chart title, project and months" do
    sign_in_as @admin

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

  test "a project with no cash flow still gets Reporting with a note instead of the PDF report" do
    sign_in_as @admin
    @project.cash_flows.delete_all

    get reporting_project_path(@project)
    assert_response :success
    assert_select "h1", text: "Reporting"
    assert_select "#reports a", text: "Open Cash flow PDF", count: 0
    assert_match(/No cash flow yet/, css_select("#reports").first.text)
  end

  test "clients can open Reporting and download the Cash flow PDF and graph PDF" do
    client = @org.users.create!(username: "reporting_client", email: "reporting_client@example.com",
                                password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :client)
    client.project_memberships.create!(project: @project)
    @flow.cash_flow_shares.create!(user: client)
    sign_in_as client

    get reporting_project_path(@project)
    assert_response :success
    assert_select "#reports a[href=?]", document_project_cash_flow_path(@project, @flow, format: :pdf)
    assert_select "[data-reporting-chart='monthly_cash_flow_forecast'] a[href=?]",
                  reporting_output_project_path(@project, chart_key: "monthly_cash_flow_forecast", output: "pdf")

    get document_project_cash_flow_path(@project, @flow, format: :pdf)
    assert_response :success
    assert_equal "application/pdf", response.media_type

    get reporting_output_project_path(@project, chart_key: "monthly_cash_flow_forecast", output: "pdf")
    assert_response :success
    assert_equal "application/pdf", response.media_type
  end
end

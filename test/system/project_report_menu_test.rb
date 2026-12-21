# frozen_string_literal: true

require "application_system_test_case"

# The Reporting navigation item opens a Reports menu listing each downloadable
# report, both in the desktop project menu and the mobile header drawer.
class ProjectReportMenuTest < ApplicationSystemTestCase
  setup do
    @admin = users(:admin_user)
    @project = organizations(:acme).projects.create!(name: "Report menu #{SecureRandom.hex(3)}", currency: "AUD")
    @structure = @project.trade_disciplines.find_by!(code: "structure")
    trade = @structure.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                      finishes_on: Date.new(2027, 3, 31))
    trade.set_cost!(amount_cents: 10_000_00)
    @flow = @project.cash_flows.create!(name: "Balanced", forecast_stance: "balanced", default: true)
  end

  teardown do
    @project&.destroy
  end

  test "the desktop Reporting menu opens each report PDF and closes on Escape or an outside click" do
    sign_in_as @admin
    visit summary_project_cash_flow_path(@project, @flow)

    assert_no_selector "#project-reporting-menu a", visible: true
    within("[data-project-menu]") { find("button[aria-label='Reports menu']").click }

    within("#project-reporting-menu") do
      assert_selector "a", text: "Cash flow report", visible: true
      assert_selector "a", text: "Monthly Cash Flow Forecast report", visible: true
      assert_selector "a", text: "Schedule / Gantt report", visible: true
      assert_includes find("a", text: "Schedule / Gantt report")["href"], "/reporting/reports/schedule_gantt"
      assert_includes find("a", text: "Cash flow report")["href"], "/reporting/reports/cash_flow"
    end
    assert_selector "[data-project-menu] button[aria-label='Reports menu'][aria-expanded='true']"

    page.send_keys(:escape)
    assert_no_selector "#project-reporting-menu a", visible: true

    within("[data-project-menu]") { find("button[aria-label='Reports menu']").click }
    assert_selector "#project-reporting-menu a", text: "Cash flow report", visible: true
    find("h1").click
    assert_no_selector "#project-reporting-menu a", visible: true
  end

  test "a reports menu item opens the HTML report page with a Download PDF option" do
    sign_in_as @admin
    visit summary_project_cash_flow_path(@project, @flow)

    within("[data-project-menu]") { find("button[aria-label='Reports menu']").click }
    within("#project-reporting-menu") { click_link "Schedule / Gantt report" }

    assert_current_path reporting_report_project_path(@project, "schedule_gantt")
    assert_selector "h1", text: "Schedule / Gantt"
    assert_selector "#graph-schedule-gantt", text: /Formwork/
    href = find("#graph-schedule-gantt a", text: "Download PDF")["href"]
    assert_includes href, "/reporting/charts/schedule_gantt/pdf"

    visit summary_project_cash_flow_path(@project, @flow)
    within("[data-project-menu]") { find("button[aria-label='Reports menu']").click }
    within("#project-reporting-menu") { click_link "Cash flow report" }
    assert_current_path reporting_report_project_path(@project, "cash_flow")
    assert_selector "h1", text: "Cash flow report"
    assert_selector "[data-cash-flow-report]"
  end

  test "the mobile drawer's Reporting menu opens each report PDF" do
    sign_in_as @admin

    resize_to(390, 800) do
      visit summary_project_cash_flow_path(@project, @flow)
      find("button[aria-label='Open menu']").click
      within("#app-menu-panel") { find("button[aria-label='Reports menu']").click }

      within("#mobile-project-reporting-menu") do
        assert_selector "a", text: "Cash flow report", visible: true
        assert_selector "a", text: "Monthly Cash Flow Forecast report", visible: true
        assert_selector "a", text: "Schedule / Gantt report", visible: true
      end
      assert_selector "#app-menu-panel button[aria-label='Reports menu'][aria-expanded='true']"
    end
  end

  private

  def resize_to(width, height)
    original = page.current_window.size
    page.current_window.resize_to(width, height)
    yield
  ensure
    page.current_window.resize_to(*original) if original
  end
end

# frozen_string_literal: true

require "test_helper"

# Every screen inside a project shares the sticky project menu bar (project +
# cash flow context and the links between project screens). Each page keeps its
# own heading and controls below it.
class ProjectMenuTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    @project = @org.projects.create!(name: "Menu job #{SecureRandom.hex(3)}", currency: "AUD")
    @structure = @project.trade_disciplines.find_by!(code: "structure")
    @trade = @structure.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                       finishes_on: Date.new(2027, 2, 26))
    @trade.set_cost!(amount_cents: 100_000_00)
    @activity = @trade.trade_activities.create!(name: "Levels 1-2", amount_cents: 40_000_00,
                                                starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 1, 31),
                                                spread: "even")
    @flow = @project.cash_flows.create!(name: "Balanced", forecast_stance: "balanced", default: true)
    @variation = @project.project_variations.create!(description: "Extra glazing", amount_cents: 10_000_00,
                                                     starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 2, 26),
                                                     effect: "hold_pc")
  end

  test "every project screen shows the shared sticky project menu with the navigation links" do
    sign_in_as @admin

    paths = [
      overview_project_path(@project),
      project_cash_flow_path(@project, @flow),
      reporting_report_project_path(@project, "cash_flow"),
      summary_project_cash_flow_path(@project, @flow),
      project_trade_disciplines_path(@project),
      project_trade_discipline_path(@project, @structure),
      project_trade_path(@project, @trade),
      new_project_trade_path(@project),
      edit_project_trade_path(@project, @trade),
      edit_project_trade_activity_path(@project, @trade, @activity),
      project_payment_certificates_path(@project),
      project_imports_path(@project),
      edit_project_cash_flow_path(@project, @flow),
      setup_project_cash_flow_path(@project, @flow, step: "workbook"),
      edit_project_path(@project),
      project_variation_path(@project, @variation),
      edit_project_variation_path(@project, @variation)
    ]

    paths.each do |path|
      get path
      assert_response :success, "expected #{path} to render"
      assert_select "main [data-project-menu]", count: 1
      assert_select "main [data-project-header]", text: /#{Regexp.escape(@flow.name)}/
      assert_select "header button[aria-label='Open menu'][aria-controls='app-menu-panel']"
      assert_select "header #app-menu-panel[data-nav-drawer-target='panel']"
      assert_select "header [data-nav-drawer-target='backdrop']"
      assert_select "header [data-app-project-links] button[aria-label='Reports menu']", text: "Reporting"
      main_nav = css_select("#app-menu-panel nav[aria-label='Mobile navigation'] a").map { |a| a.text.strip }
      assert_equal "Projects", main_nav.first
      assert_select "[data-project-menu] [data-project-reporting-menu] > button[aria-label='Reports menu']", text: "Reporting"
      assert_select "[data-project-menu] a[href=?]", overview_project_path(@project), text: "Overview"
      assert_select "[data-project-menu] a[href=?]", summary_project_cash_flow_path(@project, @flow), text: "Summary"
      assert_select "[data-project-menu] [data-project-reporting-menu] a[href=?]",
                    reporting_report_project_path(@project, "cash_flow"), text: "Cash flow report"
      assert_select "[data-project-menu] [data-project-reporting-menu] a[href=?]",
                    reporting_report_project_path(@project, "monthly_cash_flow_forecast"),
                    text: "Monthly Cash Flow Forecast report"
      assert_select "[data-project-menu] [data-project-reporting-menu] a[href=?]",
                    reporting_report_project_path(@project, "schedule_gantt"),
                    text: "Schedule / Gantt report"
      assert_select "[data-project-menu] a[href=?]", project_trade_disciplines_path(@project), text: "Trade disciplines"
      assert_select "[data-project-menu] a[href=?]", project_payment_certificates_path(@project), text: "Payment certificates"
      assert_select "[data-project-menu] a[href=?]", project_imports_path(@project), text: "Imports"
      assert_select "[data-project-menu] a", text: "Add trade", count: 0
      assert_select "[data-project-menu] a", text: "CSV", count: 0
      assert_select "[data-project-menu] a[href=?]",
                    document_project_cash_flow_path(@project, @flow, format: :csv), count: 0
      assert_select "[data-project-menu] a", text: "Edit cash flow"
    end
  end

  test "the cash flow view's header is the shared menu, with a single page title" do
    sign_in_as @admin

    get project_cash_flow_path(@project, @flow)

    assert_response :success
    assert_select "[data-project-header]", text: /#{Regexp.escape(@flow.name)}/
    assert_select "h1", text: "Cash flow", count: 1
    assert_select "p", text: /#{Regexp.escape(@flow.name)} · Balanced cash flow/
  end

  test "project screens have no back arrow; the Cash flows breadcrumb and menu navigate instead" do
    sign_in_as @admin

    [ project_trade_disciplines_path(@project),
      summary_project_cash_flow_path(@project, @flow),
      project_cash_flow_path(@project, @flow),
      reporting_report_project_path(@project, "cash_flow") ].each do |path|
      get path
      assert_response :success
      assert_select "[data-project-header] a[aria-label='Back']", count: 0
      assert_select "[data-project-header] a[href=?]", projects_path(open: @project.id), text: "Cash flows"
      assert_select "[data-project-menu] a[href=?]", project_cash_flow_path(@project, @flow), text: "Cash flow"
    end
  end

  test "Overview is the first menu button and the selected button is highlighted" do
    sign_in_as @admin

    get overview_project_path(@project)
    assert_response :success
    buttons = css_select("[data-project-menu-links] > a, [data-project-menu-links] [data-project-reporting-menu] > button").map { |el| el.text.strip }
    assert_equal [ "Overview", "Summary", "Cash flow", "Trade disciplines", "Payment certificates", "Reporting", "Imports", "Edit cash flow" ], buttons
    assert_select "[data-project-menu] a.app-button--primary", text: "Overview", count: 1
    assert_select "[data-project-menu] a.app-button--primary", count: 1

    get summary_project_cash_flow_path(@project, @flow)
    assert_response :success
    assert_select "[data-project-menu] a.app-button--primary", text: "Summary", count: 1
    assert_select "[data-project-menu] a.app-button--primary", count: 1

    get project_cash_flow_path(@project, @flow)
    assert_select "[data-project-menu] a.app-button--primary", text: "Cash flow", count: 1

    get reporting_report_project_path(@project, "cash_flow")
    assert_select "[data-project-menu] button[aria-label='Reports menu'].app-button--primary", text: "Reporting", count: 1

    get project_trade_disciplines_path(@project)
    assert_select "[data-project-menu] a.app-button--primary", text: "Trade disciplines", count: 1

    get project_payment_certificates_path(@project)
    assert_select "[data-project-menu] a.app-button--primary", text: "Payment certificates", count: 1

    get project_imports_path(@project)
    assert_select "[data-project-menu] a.app-button--primary", text: "Imports", count: 1

    get edit_project_cash_flow_path(@project, @flow)
    assert_select "[data-project-menu] a.app-button--primary", text: "Edit cash flow", count: 1
  end

  test "other project screens keep their own heading and controls below the menu" do
    sign_in_as @admin

    get summary_project_cash_flow_path(@project, @flow)

    assert_response :success
    assert_select "main [data-project-menu]"
    assert_select "h1", text: "Summary", count: 1
    assert_select "[data-project-menu] a", text: "Forecast", count: 0
    assert_select "[data-project-menu] a", text: "Baseline", count: 0
    assert_select "a", text: "Forecast"
    assert_select "a", text: "Baseline"
    assert_select "#summary-tiles", count: 1
  end

  test "the Summary page keeps the same menu and layout on both Forecast and Baseline" do
    sign_in_as @admin

    [ summary_project_cash_flow_path(@project, @flow),
      summary_project_cash_flow_path(@project, @flow, side: "baseline") ].each do |path|
      get path
      assert_response :success
      assert_select "main [data-project-menu]", count: 1
      assert_select "h1", text: "Summary", count: 1
      assert_select "a", text: "Forecast"
      assert_select "a", text: "Baseline"
      assert_select "a", text: "Amounts"
      assert_select "a", text: "Percentage"
      assert_select "#summary-tiles", count: 1
    end
  end

  test "clients get the shared menu without the editing buttons" do
    client = @org.users.create!(username: "menu_client", email: "menu_client@example.com",
                                password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :client)
    client.project_memberships.create!(project: @project)
    @flow.cash_flow_shares.create!(user: client)
    sign_in_as client

    get project_cash_flow_path(@project, @flow)
    assert_response :success
    assert_select "[data-project-menu] button[aria-label='Reports menu']", text: "Reporting"
    assert_select "[data-project-menu] a", text: "Summary"
    assert_select "[data-project-menu] a", text: "Trade disciplines"
    assert_select "[data-project-menu] a", text: "Add trade", count: 0
    assert_select "[data-project-menu] a", text: "CSV", count: 0
    assert_select "[data-project-menu] a", text: "Edit cash flow", count: 0
  end

  test "a project with no cash flow keeps the menu without cash flow actions" do
    sign_in_as @admin
    @project.cash_flows.delete_all

    get project_path(@project)
    assert_redirected_to new_project_cash_flow_path(@project)
    follow_redirect!
    assert_response :success
    assert_select "[data-project-menu]"
    assert_match(/no cash flow yet/, css_select("[data-project-header]").first.text)
    assert_select "[data-project-menu] button[aria-label='Reports menu']", text: "Reporting"
    assert_select "[data-project-menu] a", text: "Summary", count: 0
    assert_select "[data-project-menu] a", text: "Cash flow report", count: 0
    assert_select "[data-project-menu] a", text: "CSV", count: 0
    assert_select "[data-project-menu] a", text: "Add trade", count: 0
    assert_select "[data-project-menu] a", text: "Edit cash flow", count: 0
  end

  test "the menu does not appear outside a project" do
    sign_in_as @admin
    @org.projects.create!(name: "Second #{SecureRandom.hex(3)}", currency: "AUD")

    get projects_path
    assert_response :success
    assert_select "[data-project-menu]", count: 0

    get admin_dashboard_path
    assert_response :success
    assert_select "[data-project-menu]", count: 0
  end

  test "the Reporting navigation is a dropdown menu listing each report PDF" do
    sign_in_as @admin

    get summary_project_cash_flow_path(@project, @flow)
    assert_response :success
    assert_select "[data-project-menu] #project-reporting-menu[role='menu'][aria-label='Reports']", count: 1
    assert_select "[data-project-menu] button[aria-label='Reports menu'][aria-haspopup='true'][aria-expanded='false'][aria-controls='project-reporting-menu']", count: 1
    assert_select "#project-reporting-menu a[role='menuitem']", count: 3
    assert_select "#project-reporting-menu a[role='menuitem']", text: "Cash flow report"
    assert_select "#project-reporting-menu a[role='menuitem']", text: "Monthly Cash Flow Forecast report"
    assert_select "#project-reporting-menu a[role='menuitem']", text: "Schedule / Gantt report"

    get reporting_report_project_path(@project, "monthly_cash_flow_forecast", range: "fy")
    assert_response :success
    assert_select "#project-reporting-menu a[href=?]",
                  reporting_report_project_path(@project, "monthly_cash_flow_forecast", range: "fy"),
                  text: "Monthly Cash Flow Forecast report"
    assert_select "#project-reporting-menu a[href=?]",
                  reporting_report_project_path(@project, "schedule_gantt", range: "fy"),
                  text: "Schedule / Gantt report"
    assert_select "#project-reporting-menu a[href=?]",
                  reporting_report_project_path(@project, "cash_flow"), text: "Cash flow report"
  end
end

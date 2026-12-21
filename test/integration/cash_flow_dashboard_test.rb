# frozen_string_literal: true

require "test_helper"

# The project landing Cash flow control overview: headline numbers, cumulative
# chart, next actions and why cash moved, plus the slimmed Cash flow work page.
class CashFlowDashboardIntegrationTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    @project = @org.projects.create!(name: "Dashboard job #{SecureRandom.hex(3)}", currency: "AUD")
    @structure = @project.trade_disciplines.find_by!(code: "structure")
    @trade = @structure.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                       finishes_on: Date.new(2027, 3, 31))
    @trade.set_cost!(amount_cents: 300_000_00)
    @flow = @project.cash_flows.create!(name: "Balanced", forecast_stance: "balanced",
                                        contingency_pct: 2.5, default: true)
  end

  test "the project overview shows the cash flow control dashboard" do
    sign_in_as @admin

    get overview_project_path(@project)
    assert_response :success

    assert_select "h1", text: "Cash flow control"
    assert_select "[data-cash-flow-dashboard]"
    assert_select "[data-project-menu] a.app-button--primary", text: "Overview", count: 1
    assert_select "[data-project-menu-links] > a", text: "Overview", count: 1
    assert_select "[data-cash-flow-dashboard] p", text: "Forecast at completion"
    assert_select "[data-cash-flow-dashboard] p", text: /\$307,500\.00/
    assert_select "[data-cash-flow-dashboard]", text: /\$300,000\.00/
    assert_select "[data-cash-flow-dashboard] svg[role='img'][aria-label^='Cumulative cash position']"
    assert_select "[data-cash-flow-dashboard] h2", text: "Cumulative cash position"
    assert_select "[data-cash-flow-dashboard] h2", text: "Next actions"
    assert_select "[data-cash-flow-dashboard] h2", text: "Why cash moved"
    assert_select "[data-cash-flow-dashboard] a[href=?]", project_cash_flow_path(@project, @flow),
                  text: /Manage delays & variations/
    assert_select "[data-cash-flow-dashboard] a[href=?]", reporting_report_project_path(@project, "cash_flow"),
                  text: "Reports"
  end

  test "the overview surfaces certificate differences, recent changes and actions" do
    sign_in_as @admin
    @project.project_variations.create!(description: "Extra facade glazing", amount_cents: 30_000_00,
                                        starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                                        effect: "hold_pc")
    @project.delays.create!(kind: "weather", label: "March rain", starts_on: Date.new(2027, 2, 1),
                            finishes_on: Date.new(2027, 2, 28), days_lost: 5, scope: "project", method: "stretch")
    certificate = @project.payment_certificates.create!(
      number: 11, date_issued: Date.new(2027, 1, 10), reference_date: Date.new(2026, 12, 31),
      payment_due_on: Date.new(2027, 1, 21), claimed_cents: 100_000_00, assessed_cents: 90_000_00,
      previously_certified_cents: 0, assessed_to_date_cents: 90_000_00,
      contract_works_cents: 300_000_00, variations_cents: 0, contract_total_cents: 300_000_00,
      confirmed_at: Time.current
    )

    get overview_project_path(@project)
    assert_response :success

    assert_select "[data-cash-flow-dashboard]", text: /Current certificate|Latest certificate/
    assert_select "[data-cash-flow-dashboard]", text: /−\$10,000\.00/
    assert_select "[data-cash-flow-dashboard]", text: /Follow up certificate 11/
    assert_select "[data-cash-flow-dashboard] a[href=?]", project_payment_certificate_path(@project, certificate)
    assert_select "[data-cash-flow-dashboard]", text: /Why cash moved/
    assert_select "[data-cash-flow-dashboard]", text: /Extra facade glazing/
    assert_select "[data-cash-flow-dashboard]", text: /March rain/
    assert_select "[data-cash-flow-dashboard]", text: /Payment Schedule No\. 11/
    assert_select "[data-cash-flow-dashboard]", text: /not dated from the programme/
  end

  test "the Cash flow work page is slimmed to the delay, variation and cash-by-month controls" do
    sign_in_as @admin

    get project_cash_flow_path(@project, @flow)
    assert_response :success

    assert_select "h1", text: "Cash flow"
    assert_select "section#delays", count: 1
    assert_select "section#variations", count: 1
    assert_select "section#cash-by-month", count: 1
    assert_select "section#import", count: 0
    assert_select "p", text: /Projected total at completion/, count: 0
    assert_select "p", text: /Baseline cash/, count: 0
    assert_select "p", text: /Days lost/, count: 0
    assert_select "a[href=?]", summary_project_cash_flow_path(@project, @flow), text: "Open Summary"
    assert_select "a[href=?]", edit_project_cash_flow_path(@project, @flow), text: "Change the stance"
  end

  test "clients can view the read-only overview without editing controls" do
    client = @org.users.create!(username: "dash_client", email: "dash_client@example.com",
                                password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :client)
    client.project_memberships.create!(project: @project)
    @flow.cash_flow_shares.create!(user: client)
    sign_in_as client

    get overview_project_path(@project)
    assert_response :success
    assert_select "h1", text: "Cash flow control"
    assert_select "a[href=?]", edit_project_cash_flow_path(@project, @flow), count: 0
    assert_select "form[action=?]", project_delays_path(@project), count: 0
  end

  test "a project with no cash flow opens the new cash flow wizard instead of the overview" do
    sign_in_as @admin
    @project.cash_flows.delete_all

    get overview_project_path(@project)
    assert_redirected_to new_project_cash_flow_path(@project)
  end
end

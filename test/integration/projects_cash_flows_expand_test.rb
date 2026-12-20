# frozen_string_literal: true

require "test_helper"

# The projects list expands each project row to show its cash flows (or the empty
# state) underneath, with the same management actions as the project landing page.
class ProjectsCashFlowsExpandTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
    @project = @org.projects.create!(name: "Expand project #{SecureRandom.hex(3)}", currency: "AUD")
    @other = @org.projects.create!(name: "Other project #{SecureRandom.hex(3)}", currency: "AUD")
    @default_flow = @project.cash_flows.create!(name: "Baseline", forecast_stance: "balanced", default: true)
    @secondary_flow = @project.cash_flows.create!(name: "Aggressive case", forecast_stance: "aggressive")
  end

  test "each project row expands to list its cash flows with actions" do
    sign_in_as @admin

    get projects_path
    assert_response :success

    assert_select "table[data-controller='disclosure']"
    assert_select "thead", text: /Projected at completion/, count: 0
    assert_select "tr.project-row .project-money--projected", count: 0
    assert_select "tr.project-row a[href=?]", project_path(@project), count: 0
    assert_select "button[data-disclosure-id=?][aria-controls=?][aria-expanded='true']", @project.id.to_s,
                  "project-cash-flows-#{@project.id}"
    assert_select "tr#project-cash-flows-#{@project.id}:not([hidden])[data-disclosure-target='panel']"

    panel = css_select("#project-cash-flows-#{@project.id}").first
    assert_includes panel.text, "Baseline"
    assert_includes panel.text, "Aggressive case"
    assert_includes panel.text, "default"
    assert_includes panel.text, "Balanced"
    assert_includes panel.text, "Aggressive"
    assert_select "#project-cash-flows-#{@project.id} p", text: "Projected at completion", count: 2
    assert_select "#project-cash-flows-#{@project.id} a[href=?]",
                  summary_project_cash_flow_path(@project, @default_flow), text: "Open"
    assert_select "#project-cash-flows-#{@project.id} a[href=?]",
                  edit_project_cash_flow_path(@project, @secondary_flow), text: "Edit"
    assert_select "#project-cash-flows-#{@project.id} form[action=?]",
                  make_default_project_cash_flow_path(@project, @secondary_flow)
    assert_select "#project-cash-flows-#{@project.id} a[href=?]",
                  confirm_destroy_project_cash_flow_path(@project, @secondary_flow), text: "Delete cash flow"
    assert_select "#project-cash-flows-#{@project.id} a[href=?]", new_project_cash_flow_path(@project),
                  text: "New cash flow"
    assert_select "#project-cash-flows-#{@project.id} a[href=?]",
                  share_project_cash_flow_path(@project, @default_flow), text: "Share"
    assert_select "#project-cash-flows-#{@project.id} a[href=?]", edit_project_path(@project),
                  text: "Project settings"
  end

  test "the projects list shows every project expanded by default" do
    sign_in_as @admin

    get projects_path(open: @project.id)
    assert_response :success

    assert_select "button[aria-controls=?][aria-expanded='true']", "project-cash-flows-#{@project.id}"
    assert_select "tr#project-cash-flows-#{@project.id}:not([hidden])"
    assert_select "button[aria-controls=?][aria-expanded='true']", "project-cash-flows-#{@other.id}"
    assert_select "tr#project-cash-flows-#{@other.id}:not([hidden])"
  end

  test "a project with no cash flows expands to an empty note and a create link" do
    sign_in_as @admin

    get projects_path
    assert_response :success

    assert_select "button[aria-controls=?][aria-expanded='true']", "project-cash-flows-#{@other.id}"
    assert_select "tr#project-cash-flows-#{@other.id}:not([hidden])"
    panel = css_select("#project-cash-flows-#{@other.id}").first
    assert_includes panel.text, "No cash flows yet."
    assert_select "#project-cash-flows-#{@other.id} a[href=?]", new_project_cash_flow_path(@other),
                  text: "Create your first cash flow"
    assert_select "#project-cash-flows-#{@other.id} a[href=?]", edit_project_path(@other),
                  text: "Project settings"
  end

  test "clients see the cash flows read-only under an expanded project" do
    client = @org.users.create!(username: "list_client", email: "list_client@example.com",
                                password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*", role: :client)
    client.project_memberships.create!(project: @project)
    client.project_memberships.create!(project: @other)
    @default_flow.cash_flow_shares.create!(user: client)
    sign_in_as client

    get projects_path
    assert_response :success

    assert_select "#project-cash-flows-#{@project.id} a[href=?]",
                  summary_project_cash_flow_path(@project, @default_flow), text: "Open"
    assert_select "#project-cash-flows-#{@project.id} a", text: /Edit|Remove|Delete|New cash flow|Share/, count: 0
    assert_select "#project-cash-flows-#{@project.id} a[href=?]", edit_project_path(@project), count: 0
    assert_select "#project-cash-flows-#{@project.id} form", count: 0
    assert_select "#project-cash-flows-#{@other.id} a[href=?]", new_project_cash_flow_path(@other), count: 0
    assert_select "#project-cash-flows-#{@other.id} a[href=?]", edit_project_path(@other), count: 0
  end
end

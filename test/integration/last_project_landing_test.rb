# frozen_string_literal: true

require "test_helper"

# Sign-in and "/" take a staff member back to the project they were last working in.
class LastProjectLandingTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
  end

  def create_project(org: @org, name: "Kyabra")
    org.projects.create!(name: name, currency: "AUD", working_days: [ 1, 2, 3, 4, 5 ])
  end

  test "signing in goes back to the project the person was last working in" do
    project = create_project
    @admin.update_columns(last_project_id: project.id)

    sign_in_as @admin
    get root_path

    assert_redirected_to project_path(project)
  end

  test "project_path opens the overview for the cash flow the person was last viewing in the session" do
    project = create_project(name: "Remembered flow project")
    sign_in_as @admin
    project.cash_flows.create!(name: "Default flow", forecast_stance: "balanced", default: true)
    remembered_flow = project.cash_flows.create!(name: "Working flow", forecast_stance: "conservative")

    get summary_project_cash_flow_path(project, remembered_flow)
    assert_response :success

    get project_path(project)
    assert_redirected_to overview_project_path(project)
    follow_redirect!
    assert_response :success
    assert_select "[data-project-header]", text: /Working flow/
    assert_select "[data-cash-flow-dashboard] h1", text: "Cash flow control"
  end

  test "project_path falls back to the default cash flow when nothing is remembered" do
    project = create_project(name: "Fallback flow project")
    sign_in_as @admin
    project.cash_flows.create!(name: "Default flow", forecast_stance: "balanced", default: true)

    get project_path(project)
    assert_redirected_to overview_project_path(project)
    follow_redirect!
    assert_response :success
    assert_select "[data-project-header]", text: /Default flow/
  end

  test "root takes a signed-in person back to the project they were last working in" do
    project = create_project
    sign_in_as @admin
    @admin.update_columns(last_project_id: project.id)

    get root_path

    assert_redirected_to project_path(project)
  end

  test "opening a project page remembers it" do
    project = create_project
    sign_in_as @admin

    get project_path(project)
    assert_redirected_to new_project_cash_flow_path(project)
    follow_redirect!

    assert_response :success
    assert_equal project.id, @admin.reload.last_project_id
  end

  test "a page deeper in the project remembers it too" do
    project = create_project
    discipline = project.trade_disciplines.first
    sign_in_as @admin

    get project_trade_discipline_path(project, discipline)
    assert_response :success
    assert_equal project.id, @admin.reload.last_project_id

    @admin.update_columns(last_project_id: nil)
    get new_project_trade_path(project)
    assert_response :success
    assert_equal project.id, @admin.reload.last_project_id
  end

  test "the projects list does not choose a project" do
    project = create_project
    sign_in_as @admin

    get projects_path

    assert_response :success
    assert_select ".project-name", text: project.name
    assert_nil @admin.reload.last_project_id
    assert project.persisted?
  end

  test "root falls back to the dashboard when no project is remembered" do
    sign_in_as @admin

    get root_path

    assert_redirected_to admin_dashboard_path
  end

  test "root sends a member to their account" do
    sign_in_as users(:verified_user)

    get root_path

    assert_redirected_to edit_user_path
  end

  test "root shows the public landing page to a visitor" do
    get root_path

    assert_response :success
    assert_select "h1", text: /Know where the cash lands/
    assert_select "a[href=?]", sign_in_path, minimum: 1
  end

  test "a deleted project is forgotten and the dashboard takes its place" do
    project = create_project
    sign_in_as @admin
    @admin.update_columns(last_project_id: project.id)

    project.destroy

    assert_nil @admin.reload.last_project_id
    get root_path
    assert_redirected_to admin_dashboard_path
  end

  test "a project from another organization is never the landing" do
    elsewhere = create_project(org: organizations(:globex), name: "Not Yours")
    sign_in_as @admin
    @admin.update_columns(last_project_id: elsewhere.id)

    get root_path

    assert_redirected_to admin_dashboard_path
  end

  test "a page asked for before signing in still wins over the remembered project" do
    project = create_project
    @admin.update_columns(last_project_id: project.id)
    discipline = project.trade_disciplines.first
    wanted = project_trade_discipline_path(project, discipline)

    get wanted
    assert_redirected_to sign_in_path

    post sign_in_url, params: { email: @admin.email, password: "Secret1*3*5*" }
    complete_two_factor!(@admin)
    follow_redirect!

    assert_select "a[href=?]", wanted, text: "Continue to CashPlaner"
  end

  test "the super admin, who has no organization, lands on the dashboard" do
    project = create_project
    super_admin = users(:super_admin_user)
    super_admin.update_columns(last_project_id: project.id)

    post sign_in_url, params: { email: super_admin.email, password: "Secret1*3*5*" }
    complete_two_factor!(super_admin)
    follow_redirect!

    assert_select "a[href=?]", admin_dashboard_path, text: "Continue to CashPlaner"
  end
end

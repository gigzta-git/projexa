# frozen_string_literal: true

require "test_helper"

# The top bar's Trade disciplines item: the project you are in, else the one you were last
# working in; hidden when there is no project to show.
class NavTradeStructureTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @project = organizations(:acme).projects.create!(name: "Nav project #{SecureRandom.hex(3)}")
    @structure_path = project_trade_disciplines_path(@project)
  end

  test "the nav item opens the project you are in" do
    sign_in_as @admin

    get project_path(@project)

    assert_response :success
    # Desktop and small-screen nav rows both carry the item (the project page also
    # has its own Trade disciplines header button, hence scoping to the nav).
    assert_select "header nav a[href=?]", @structure_path, text: "Trade disciplines", count: 2
  end

  test "it is active on the structure page instead of Projects" do
    sign_in_as @admin

    get @structure_path

    assert_response :success
    assert_select "a.top-nav-item-active[href=?]", @structure_path, text: "Trade disciplines", count: 2
    assert_select "a.top-nav-item-active[href=?]", projects_path, count: 0
  end

  test "it remembers the project you were last working in" do
    sign_in_as @admin
    get project_path(@project)
    assert_equal @project.id, @admin.reload.last_project_id

    get admin_dashboard_path

    assert_response :success
    assert_select "a[href=?]", @structure_path, text: "Trade disciplines", count: 2
  end

  test "it is hidden when no project is remembered and there is more than one project" do
    organizations(:acme).projects.create!(name: "Second nav job")
    sign_in_as @admin
    @admin.update_columns(last_project_id: nil)

    get admin_dashboard_path

    assert_response :success
    assert_select "a", text: "Trade disciplines", count: 0
  end

  test "it is shown when the person has a single project even before visiting it" do
    sign_in_as @admin
    @admin.update_columns(last_project_id: nil)

    get admin_dashboard_path

    assert_response :success
    assert_select "a[href=?]", @structure_path, text: "Trade disciplines", count: 2
  end

  test "a deleted project takes the nav item with it" do
    sign_in_as @admin
    get project_path(@project)
    @project.destroy

    get admin_dashboard_path

    assert_response :success
    assert_select "a", text: "Trade disciplines", count: 0
  end

  test "the platform super admin, who has no projects, does not get it" do
    sign_in_as users(:super_admin_user)

    get admin_dashboard_path

    assert_response :success
    assert_select "a", text: "Trade disciplines", count: 0
  end
end

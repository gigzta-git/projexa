# frozen_string_literal: true

require "test_helper"

# Trade disciplines is reached from the project header, not duplicated in the top
# navigation bar (the top bar keeps Projects only).
class NavTradeStructureTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @project = organizations(:acme).projects.create!(name: "Nav project #{SecureRandom.hex(3)}")
    @structure_path = project_trade_disciplines_path(@project)
  end

  test "the top navigation keeps Projects only; the project page carries Trade disciplines" do
    sign_in_as @admin

    get cash_flow_view_path(@project)

    assert_response :success
    assert_select "header nav a[href=?]", projects_path, text: "Projects", count: 2
    assert_select "header nav a", text: "Trade disciplines", count: 0
    assert_select "main a[href=?]", @structure_path, text: "Trade disciplines"
  end

  test "the top navigation never shows Trade disciplines on the dashboard or projects list" do
    sign_in_as @admin

    get admin_dashboard_path
    assert_response :success
    assert_select "header nav a", text: "Trade disciplines", count: 0

    organizations(:acme).projects.create!(name: "Second nav job #{SecureRandom.hex(3)}")
    get projects_path
    assert_response :success
    assert_select "header nav a", text: "Trade disciplines", count: 0
  end

  test "Trade disciplines inside a project keeps Projects highlighted as the active top item" do
    sign_in_as @admin

    get @structure_path

    assert_response :success
    assert_select "a.top-nav-item-active[href=?]", projects_path, count: 2
    assert_select "header nav a", text: "Trade disciplines", count: 0
  end
end

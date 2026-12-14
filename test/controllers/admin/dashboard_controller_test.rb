# frozen_string_literal: true

require "test_helper"

class Admin::DashboardControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @intake_user = users(:verified_user)
  end

  test "should redirect non-admin user to root" do
    sign_in_as(@intake_user)
    get admin_root_url
    assert_redirected_to root_url
    assert_equal "You are not authorized to access the admin area.", flash[:alert]
  end

  test "should redirect unauthenticated visitor to sign in" do
    get admin_root_url
    assert_redirected_to sign_in_url
  end

  test "admin lands on the dashboard from the admin root" do
    sign_in_as(@admin)
    get admin_root_url
    assert_redirected_to admin_dashboard_url
  end

  test "admin can access dashboard" do
    sign_in_as(@admin)
    get admin_dashboard_url
    assert_response :success
    assert_select "h1", text: /^Dashboard$/
  end
end

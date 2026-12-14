# frozen_string_literal: true

require "test_helper"

class AdminNavigationTest < ActionDispatch::IntegrationTest
  test "super admin can access organizations and the admin area" do
    sign_in_as(users(:super_admin_user))

    get admin_root_path
    assert_redirected_to admin_dashboard_path

    get admin_dashboard_path
    assert_response :success

    get admin_organizations_path
    assert_response :success
    assert_select "h1", /Organizations/
    # Read-only: organizations come from sign-up.
    assert_select "a", text: /Create Organization/, count: 0
  end

  test "super admin can reach user management and create a user in a chosen organization" do
    sign_in_as(users(:super_admin_user))

    get admin_users_path
    assert_response :success

    get new_admin_user_path
    assert_response :success

    org = organizations(:globex)
    assert_difference("User.count", 1) do
      post admin_users_path, params: {
        user: {
          username: "sacreated",
          email: "sacreated@example.com",
          password: "password123",
          password_confirmation: "password123",
          role: "member",
          organization_id: org.id
        }
      }
    end
    created = User.find_by(username: "sacreated")
    assert_equal org, created.organization
    assert created.member?
  end

  test "super admin creating a user without an organization is rejected" do
    sign_in_as(users(:super_admin_user))

    assert_no_difference("User.count") do
      post admin_users_path, params: {
        user: {
          username: "noorguser",
          email: "noorguser@example.com",
          password: "password123",
          password_confirmation: "password123",
          role: "member"
        }
      }
    end
    assert_response :unprocessable_entity
  end

  test "an organization's page is read-only for the super admin" do
    sign_in_as(users(:super_admin_user))
    org = organizations(:acme)

    get admin_organization_path(org)

    assert_response :success
    assert_select "h1", text: /#{Regexp.escape(org.name)}/
    assert_select "a", text: "Edit", count: 0
    assert_select "form[action=?]", admin_organization_path(org), count: 0
  end

  test "an organization admin cannot manage organizations" do
    sign_in_as(users(:admin_user))

    get admin_organizations_path
    assert_redirected_to admin_root_path
  end

  test "a member cannot reach the admin area" do
    sign_in_as(users(:verified_user))

    get admin_root_path
    assert_redirected_to root_path
  end

  test "the admin header offers the screens a company admin may use" do
    sign_in_as(users(:admin_user))

    get admin_dashboard_path
    assert_response :success

    assert_select "header a[href=?]", admin_dashboard_path
    assert_select "header a[href=?]", admin_users_path
    assert_select "header a[href=?]", admin_activity_index_path
    assert_select "header a[href=?]", edit_admin_organization_settings_path
    # Organizations are the platform owner's screen only.
    assert_select "header a[href=?]", admin_organizations_path, count: 0
  end

  test "the admin header offers organizations to the super admin" do
    sign_in_as(users(:super_admin_user))

    get admin_dashboard_path
    assert_response :success

    assert_select "header a[href=?]", admin_organizations_path
    # The super admin belongs to no organization, so it has no organization settings.
    assert_select "header a[href=?]", edit_admin_organization_settings_path, count: 0
  end

  test "there is no link into the removed intake screens" do
    sign_in_as(users(:admin_user))

    get admin_dashboard_path
    assert_response :success
    assert_no_match(/inspections|Submissions|Forms/, response.body)
  end
end

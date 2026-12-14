# frozen_string_literal: true

require "test_helper"

class Admin::UsersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @worker_user = users(:verified_user)
  end

  test "non-admin cannot access admin users index" do
    sign_in_as(@worker_user)
    get admin_users_url
    assert_redirected_to root_url
  end

  test "admin can list users" do
    sign_in_as(@admin)
    get admin_users_url
    assert_response :success
    assert_select "h1", text: /Users/i
  end

  test "admin can search users" do
    sign_in_as(@admin)
    get admin_users_url, params: { query: @worker_user.username }
    assert_response :success
    assert_select "a", text: @worker_user.username
  end

  test "admin can filter to pending invitations" do
    sign_in_as(@admin)
    get admin_users_url, params: { role: "pending" }
    assert_response :success
    assert_select "a", text: users(:invited_user).username
    assert_select "a", text: @worker_user.username, count: 0
  end

  test "admin can view new user form" do
    sign_in_as(@admin)
    get new_admin_user_url
    assert_response :success
    assert_select "h1", text: /New user/i
  end

  test "admin can create a member" do
    sign_in_as(@admin)
    assert_difference("User.count", 1) do
      post admin_users_url, params: {
        user: {
          username: "brandnew",
          email: "brandnew@example.com",
          password: "password123",
          password_confirmation: "password123",
          role: "member"
        }
      }
    end

    new_user = User.find_by(email: "brandnew@example.com")
    assert new_user.present?
    assert new_user.member?
    assert_equal @admin.organization, new_user.organization
    assert_redirected_to admin_users_url
  end

  test "admin cannot escalate a new user to super_admin via the form" do
    sign_in_as(@admin)
    post admin_users_url, params: {
      user: {
        username: "sneaky",
        email: "sneaky@example.com",
        password: "password123",
        password_confirmation: "password123",
        role: "super_admin"
      }
    }
    created = User.find_by(username: "sneaky")
    assert created.present?
    assert_not created.super_admin?, "super_admin must never be assignable via the form"
    assert created.member?
  end

  test "admin can create another admin user" do
    sign_in_as(@admin)
    assert_difference("User.count", 1) do
      post admin_users_url, params: {
        user: {
          username: "secondadmin",
          email: "secondadmin@example.com",
          password: "password123",
          password_confirmation: "password123",
          role: "admin"
        }
      }
    end

    created_admin = User.find_by(email: "secondadmin@example.com")
    assert created_admin.admin?
    assert_redirected_to admin_users_url
  end

  test "a user with no password is rejected" do
    sign_in_as(@admin)
    assert_no_difference("User.count") do
      post admin_users_url, params: {
        user: {
          username: "nopassword",
          email: "nopassword@example.com",
          role: "member"
        }
      }
    end
    assert_response :unprocessable_entity
  end

  test "admin can show user details" do
    sign_in_as(@admin)
    get admin_user_url(@worker_user)
    assert_response :success
    assert_select "h1", text: @worker_user.username
  end

  test "admin can edit and update user" do
    sign_in_as(@admin)
    get edit_admin_user_url(@worker_user)
    assert_response :success

    patch admin_user_url(@worker_user), params: {
      user: {
        username: "updated_name",
        role: "admin"
      }
    }

    assert_redirected_to admin_user_url(@worker_user)
    assert_equal "updated_name", @worker_user.reload.username
    assert @worker_user.admin?
  end

  test "admin can reset someone's password without knowing the current one" do
    sign_in_as(@admin)

    patch admin_user_url(@worker_user), params: {
      user: { password: "brand-new-pass", password_confirmation: "brand-new-pass" }
    }

    assert_redirected_to admin_user_url(@worker_user)
    assert @worker_user.reload.authenticate("brand-new-pass")
  end

  test "admin can toggle user role" do
    sign_in_as(@admin)
    assert_not @worker_user.admin?

    patch toggle_role_admin_user_path(@worker_user)
    assert @worker_user.reload.admin?

    patch toggle_role_admin_user_path(@worker_user)
    assert_not @worker_user.reload.admin?
  end

  test "admin cannot toggle their own role" do
    sign_in_as(@admin)
    patch toggle_role_admin_user_path(@admin)
    assert_redirected_to admin_users_path
    assert_equal "You cannot change your own role.", flash[:alert]
    assert @admin.reload.admin?
  end

  test "an organization admin cannot even reach the platform super admin" do
    super_admin = users(:super_admin_user)
    sign_in_as(@admin)

    # The super admin belongs to no organization, so an organization's admin never
    # sees them: the record is not found rather than refused.
    get admin_user_url(super_admin)
    assert_response :not_found

    patch admin_user_url(super_admin), params: { user: { role: "admin" } }
    assert_response :not_found
    assert super_admin.reload.super_admin?
    assert User.exists?(super_admin.id)
  end

  test "admin cannot reach another organization's user" do
    sign_in_as(@admin)
    get admin_user_url(users(:other_user))
    assert_response :not_found
  end

  test "admin can delete user" do
    sign_in_as(@admin)
    assert_difference("User.count", -1) do
      delete admin_user_url(@worker_user)
    end
    assert_redirected_to admin_users_url
  end

  test "admin cannot delete their own account" do
    sign_in_as(@admin)
    assert_no_difference("User.count") do
      delete admin_user_url(@admin)
    end
    assert_redirected_to admin_users_url
    assert_equal "You cannot delete your own account.", flash[:alert]
  end

  test "the super admin can assign a user to any organization" do
    super_admin = users(:super_admin_user)
    sign_in_as(super_admin)

    patch admin_user_url(@worker_user), params: {
      user: { organization_id: organizations(:globex).id }
    }

    assert_redirected_to admin_user_url(@worker_user)
    assert_equal organizations(:globex), @worker_user.reload.organization
  end

  test "admin can resend a pending invitation" do
    invited = users(:invited_user)
    sign_in_as(@admin)

    assert_enqueued_emails 1 do
      post resend_invitation_admin_user_path(invited)
    end
    assert_redirected_to admin_users_url
  end
end

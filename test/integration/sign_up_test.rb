# frozen_string_literal: true

require "test_helper"

# Self-serve account creation: an organization and its first admin in one form.
class SignUpTest < ActionDispatch::IntegrationTest
  test "the sign-up form is public" do
    get sign_up_path

    assert_response :success
    assert_select "h1", text: /Create your account/
    assert_select "input[name='sign_up[organization_name]']"
    assert_select "input[name='sign_up[username]']"
    assert_select "input[name='sign_up[email]']"
    assert_select "input[name='sign_up[password]']"
  end

  test "signing up creates the organization with an admin and signs them in" do
    assert_difference [ "Organization.count", "User.count" ], 1 do
      post sign_up_path, params: {
        sign_up: {
          organization_name: "Wharf Produce",
          username: "wharfadmin",
          email: "wharf@example.com",
          password: "Secret1*3*5*",
          password_confirmation: "Secret1*3*5*"
        }
      }
    end

    organization = Organization.order(:id).last
    assert_equal "Wharf Produce", organization.name

    user = User.order(:id).last
    assert_equal organization, user.organization
    assert user.admin?
    assert user.email_verification_pending?, "a self-serve account starts unverified"

    assert_redirected_to admin_dashboard_path
    assert_equal "Welcome to CashPlaner — check your email to confirm your address.", flash[:notice]

    # The new admin is signed in but must set up 2FA before reaching the app.
    follow_redirect!
    assert_redirected_to two_factor_setup_path
    follow_redirect!
    assert_response :success
    assert_select "h1", text: /Set up two-factor authentication/
  end

  test "a duplicate organization name is refused and nothing is created" do
    assert_no_difference [ "Organization.count", "User.count" ] do
      post sign_up_path, params: {
        sign_up: {
          organization_name: organizations(:acme).name,
          username: "newadmin",
          email: "new@example.com",
          password: "Secret1*3*5*",
          password_confirmation: "Secret1*3*5*"
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select "li", text: /Organization/
  end

  test "a taken username rolls the organization back" do
    assert_no_difference [ "Organization.count", "User.count" ] do
      post sign_up_path, params: {
        sign_up: {
          organization_name: "Brand New Co",
          email: "signup2@example.com",
          username: users(:admin_user).username,
          password: "Secret1*3*5*",
          password_confirmation: "Secret1*3*5*"
        }
      }
    end

    assert_response :unprocessable_entity
    refute Organization.exists?(name: "Brand New Co")
  end

  test "a signed-in user is sent away from the sign-up form" do
    sign_in_as users(:admin_user)

    get sign_up_path

    assert_redirected_to root_path
  end

  test "a self-serve sign-up without an email address is refused" do
    assert_no_difference [ "Organization.count", "User.count" ] do
      post sign_up_path, params: {
        sign_up: {
          organization_name: "No Email Co",
          username: "noemail",
          password: "Secret1*3*5*",
          password_confirmation: "Secret1*3*5*"
        }
      }
    end

    assert_response :unprocessable_entity
    assert_match(/Email/i, response.body)
  end

  test "a sign-up confirms its address by email" do
    assert_difference "ActionMailer::Base.deliveries.size", 1 do
      post sign_up_path, params: {
        sign_up: {
          organization_name: "Verify Co",
          email: "verify@example.com",
          username: "verifyadmin",
          password: "Secret1*3*5*",
          password_confirmation: "Secret1*3*5*"
        }
      }
    end

    user = User.find_by!(username: "verifyadmin")
    assert user.email_verification_pending?, "a self-serve account starts unverified"

    token = user.generate_token_for(:email_verification)
    get verify_email_path(token: token)
    assert_response :redirect
    assert user.reload.email_verified?, "the click is what verifies the address"
    refute user.email_verification_pending?

    # The link is single-use in effect: the token was salted with the pending marker,
    # so a second visit cannot verify anything.
    get verify_email_path(token: token)
    assert_redirected_to root_path
  end
end

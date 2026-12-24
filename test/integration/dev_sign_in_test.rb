# frozen_string_literal: true

require "test_helper"

# The development-only shortcut on the sign-in page: pick any user and sign in
# without a password. The action must never work outside development.
class DevSignInTest < ActionDispatch::IntegrationTest
  test "outside development the sign-in page hides the shortcut and the route refuses" do
    get sign_in_path
    assert_response :success
    assert_select "form[action=?]", dev_sign_in_path, count: 0
    assert_select "select[name='user_id']", count: 0

    target = users(:admin_user)
    assert_no_difference -> { Session.count } do
      post dev_sign_in_path, params: { user_id: target.id }
    end
    assert_response :not_found
    assert_nil Current.user
    assert_nil cookies[:session_token]
  end

  test "in development the sign-in page lists every user and signs in as the chosen one" do
    Rails.env.stub(:development?, true) do
      get sign_in_path
      assert_response :success
      assert_select "form[action=?]", dev_sign_in_path, count: 1
      assert_select "select[name='user_id'] option", count: User.count + 1 # + "Choose a user"
      User.order(:username).each do |user|
        assert_select "select[name='user_id'] option[value=?]", user.id.to_s
      end

      target = users(:admin_user)
      assert_difference -> { Session.count }, 1 do
        post dev_sign_in_path, params: { user_id: target.id }
      end
      assert_redirected_to admin_dashboard_path
      assert_match(/Signed in as #{target.username} \(development sign-in\)/, flash[:notice])
      assert cookies[:session_token].present?
      assert_equal target, Session.order(:id).last.user

      follow_redirect!
      assert_redirected_to two_factor_setup_path
      follow_redirect!
      assert_response :success
      assert_select "h1", text: /Set up two-factor authentication/i
    end
  end

  test "in development the shortcut lands each role where they belong" do
    member = users(:verified_user)
    project = organizations(:acme).projects.create!(name: "Dev landing #{SecureRandom.hex(3)}", currency: "AUD")
    member.project_memberships.create!(project: project)

    Rails.env.stub(:development?, true) do
      post dev_sign_in_path, params: { user_id: member.id }
      assert_redirected_to projects_path
    end
  end

  test "in development an unknown or missing user is refused politely" do
    Rails.env.stub(:development?, true) do
      post dev_sign_in_path, params: { user_id: 999_999 }
      assert_redirected_to sign_in_path
      assert_match(/Pick a user to sign in as/, flash[:alert])
      assert_nil cookies[:session_token]
    end
  end
end

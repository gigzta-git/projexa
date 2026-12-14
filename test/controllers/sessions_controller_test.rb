# frozen_string_literal: true

require "test_helper"

class SessionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:verified_user)
  end

  test "should get new" do
    get sign_in_url
    assert_response :success
  end

  test "an already signed-in user is redirected away from the sign-in form" do
    sign_in_as @user
    get sign_in_url
    assert_redirected_to root_url
  end

  test "an expired session is rejected and the user is sent back to sign in" do
    sign_in_as @user
    @user.sessions.last.update_columns(expires_at: 1.minute.ago)

    get admin_dashboard_url

    assert_redirected_to sign_in_url
  end

  test "signing in issues a cookie that is not permanent" do
    post sign_in_url, params: { email: @user.email, password: "Secret1*3*5*" }

    set_cookie = Array(response.headers["Set-Cookie"]).join("\n")
    assert_match(/session_token=/, set_cookie)
    assert_no_match(/expires=.*20\d\d/i, set_cookie.split("session_token").first.to_s,
                    "session cookie must not carry a 20-year permanent expiry")
  end

  test "should sign in" do
    post sign_in_url, params: { email: @user.email, password: "Secret1*3*5*" }

    # Straight to the account screen this user works in, so the notice survives.
    assert_redirected_to edit_user_path
    follow_redirect!
    assert_response :success
    assert_match "Signed in successfully", flash[:notice]
  end

  test "should sign in by username when the user has no email" do
    no_email_user = users(:no_email_user)
    post sign_in_url, params: { email: no_email_user.username, password: "Secret1*3*5*" }
    assert_redirected_to edit_user_path

    follow_redirect!
    assert_response :success
    assert_match "Signed in successfully", flash[:notice]
  end

  test "should not sign in with wrong credentials" do
    post sign_in_url, params: { email: @user.email, password: "SecretWrong1*3" }
    assert_redirected_to sign_in_url(email_hint: @user.email)
    assert_equal "Email or password is incorrect", flash[:alert]
  end

  test "should sign out" do
    sign_in_as @user
    session_record = @user.sessions.last

    delete session_url(session_record)
    assert_redirected_to sign_in_url

    follow_redirect!
    assert_response :success
    assert_select "h1", text: /Sign in/
    assert_match "Signed out successfully", flash[:notice]
  end

  # --- opportunistic purge on sign-in ------------------------------------

  def expired_session_for(user)
    session = user.sessions.create!
    session.update_columns(expires_at: 1.minute.ago)
    session
  end

  test "signing in sweeps expired sessions left by abandoned logins" do
    stale = expired_session_for(users(:no_email_user))
    live = users(:no_email_user).sessions.create!

    post sign_in_url, params: { email: @user.email, password: "Secret1*3*5*" }

    assert_not Session.exists?(stale.id), "the abandoned session should have been purged"
    assert Session.exists?(live.id), "a live session must never be purged"
  end

  test "signing in does not purge a session that has not expired" do
    fresh = @user.sessions.create!

    post sign_in_url, params: { email: @user.email, password: "Secret1*3*5*" }

    assert Session.exists?(fresh.id)
  end

  test "a failed sign-in does not sweep sessions" do
    stale = expired_session_for(users(:no_email_user))

    post sign_in_url, params: { email: @user.email, password: "wrong-password" }

    assert Session.exists?(stale.id),
           "a failed (or brute-force) attempt must cost no database work"
  end

  test "signing in still succeeds when the purge itself raises" do
    SessionPurge.stub(:call, ->(*) { raise "boom" }) do
      post sign_in_url, params: { email: @user.email, password: "Secret1*3*5*" }
    end

    assert_redirected_to edit_user_path
    assert_match "Signed in successfully", flash[:notice]
  end
end

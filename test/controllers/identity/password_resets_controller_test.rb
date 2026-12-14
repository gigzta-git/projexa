# frozen_string_literal: true

require "test_helper"

class Identity::PasswordResetsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:verified_user)
  end

  test "should get new" do
    get new_identity_password_reset_url
    assert_response :success
  end

  test "should get edit" do
    sid = @user.generate_token_for(:password_reset)

    get edit_identity_password_reset_url(sid: sid)
    assert_response :success
  end

  test "should send a password reset email" do
    assert_enqueued_email_with UserMailer, :password_reset, params: { user: @user } do
      post identity_password_reset_url, params: { email: @user.email }
    end

    assert_redirected_to sign_in_url
  end

  test "does not send a reset email for a nonexistent email but responds neutrally" do
    assert_no_enqueued_emails do
      post identity_password_reset_url, params: { email: "invalid_email@example.com" }
    end

    # Neutral response (no account probing) rather than revealing the miss.
    assert_redirected_to sign_in_url
  end

  test "does not send a reset email when no email is supplied" do
    assert_no_enqueued_emails do
      post identity_password_reset_url, params: { email: "" }
    end

    assert_redirected_to sign_in_url
  end

  test "should update password" do
    sid = @user.generate_token_for(:password_reset)

    patch identity_password_reset_url, params: { sid: sid, password: "Secret6*4*2*", password_confirmation: "Secret6*4*2*" }
    assert_redirected_to sign_in_url
  end

  test "should not update password with expired token" do
    sid = @user.generate_token_for(:password_reset)

    travel 30.minutes

    patch identity_password_reset_url, params: { sid: sid, password: "Secret6*4*2*", password_confirmation: "Secret6*4*2*" }

    assert_redirected_to new_identity_password_reset_url
    assert_equal "That password reset link is invalid", flash[:alert]
  end
end

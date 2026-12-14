# frozen_string_literal: true

require "test_helper"

class Identity::EmailsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:verified_user)
    sign_in_as(@user)
  end

  test "should get edit" do
    get edit_identity_email_url
    assert_response :success
  end

  test "should update email" do
    patch identity_email_url, params: { email: "new_email@example.com", password_challenge: "Secret1*3*5*" }
    assert_redirected_to root_url
    assert_equal "new_email@example.com", @user.reload.email
  end

  test "should not update email with wrong password challenge" do
    # User model needs to have password_challenge validation for this to work
    # Rails 7.1+ has has_secure_password :password_challenge
    # Let me check if User model has it.
    patch identity_email_url, params: { email: "new_email@example.com", password_challenge: "SecretWrong1*3" }

    assert_response :unprocessable_entity
  end
end

# frozen_string_literal: true

require "test_helper"

class PasswordsControllerTest < ActionDispatch::IntegrationTest
  # Changing a password on the form is a staff power; members get an emailed link
  # instead (see MemberPasswordLinkTest).
  setup do
    @user = users(:admin_user)
    sign_in_as(@user)
  end

  test "should get edit" do
    get edit_password_url
    assert_response :success
  end

  test "should update password" do
    patch password_url, params: { password_challenge: "Secret1*3*5*", password: "SecretNew1*3*5*", password_confirmation: "SecretNew1*3*5*" }
    unless response.redirect?
      puts "Update failed: #{@user.errors.full_messages}"
    end
    assert_redirected_to root_url
    assert @user.reload.authenticate("SecretNew1*3*5*")
  end

  test "should not update password with wrong password challenge" do
    patch password_url, params: { password_challenge: "SecretWrong1*3", password: "SecretNew1*3*5*", password_confirmation: "SecretNew1*3*5*" }
    assert_response :unprocessable_entity
  end

  test "does not change the password when the current password is omitted" do
    # The challenge field is required client-side only; sending a request that
    # omits it must not change the password.
    patch password_url, params: { password: "Hijacked1*3*5*", password_confirmation: "Hijacked1*3*5*" }

    assert_response :unprocessable_entity
    assert @user.reload.authenticate("Secret1*3*5*"), "original password must still work"
    assert_not @user.authenticate("Hijacked1*3*5*")
  end

  test "does not change the password when the challenge is sent blank" do
    patch password_url, params: { password_challenge: "", password: "Hijacked1*3*5*", password_confirmation: "Hijacked1*3*5*" }

    assert_response :unprocessable_entity
    assert @user.reload.authenticate("Secret1*3*5*")
  end
end

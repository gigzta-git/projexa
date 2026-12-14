# frozen_string_literal: true

require "test_helper"

# An administrator resets someone else's password from the Users screen. They
# can't know that person's current password, so the self-service "current
# password" rule must not apply — but it must still apply to the user's own
# password change, and a form can't switch it off.
class AdminPasswordChangeTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @target = users(:verified_user)
  end

  test "an administrator can set another person's password" do
    sign_in_as @admin

    patch admin_user_path(@target), params: { user: {
      password: "Fresh1*Pass", password_confirmation: "Fresh1*Pass"
    } }

    assert_redirected_to admin_user_path(@target)
    assert @target.reload.authenticate("Fresh1*Pass"), "the new password should work"
  end

  test "an administrator can change another person's email without their password" do
    sign_in_as @admin

    patch admin_user_path(@target), params: { user: { email: "changed.new@example.com" } }

    assert_redirected_to admin_user_path(@target)
    assert_equal "changed.new@example.com", @target.reload.email
  end

  test "changing your own password still needs the current one" do
    sign_in_as @admin

    patch password_path, params: { password: "NoChallenge1*", password_confirmation: "NoChallenge1*" }

    assert_response :unprocessable_entity
    assert_select "li", text: /Password challenge can't be blank/i
    refute @admin.reload.authenticate("NoChallenge1*")
  end

  test "a crafted form cannot switch the requirement off" do
    sign_in_as @admin

    patch password_path, params: {
      password: "NoChallenge1*", password_confirmation: "NoChallenge1*",
      user: { changed_by_administrator: "1" }
    }

    refute @admin.reload.authenticate("NoChallenge1*")
  end
end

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

  test "an administrator can set a password for a user with no email address" do
    target = users(:no_email_user)
    sign_in_as @admin

    patch admin_user_path(target), params: { user: {
      password: "Fresh1*Pass", password_confirmation: "Fresh1*Pass"
    } }

    assert_redirected_to admin_user_path(target)
    assert target.reload.authenticate("Fresh1*Pass"), "the new password should work"
  end

  test "an administrator can change another person's email without their password" do
    sign_in_as @admin

    patch admin_user_path(@target), params: { user: { email: "changed.new@example.com" } }

    assert_redirected_to admin_user_path(@target)
    assert_equal "changed.new@example.com", @target.reload.email
  end

  test "every user's admin page has a Set password card" do
    sign_in_as @admin

    get admin_user_path(users(:no_email_user))
    assert_response :success
    assert_select "section#set-password h2", text: "Set password"
    assert_select "form[action=?]", set_password_admin_user_path(users(:no_email_user))
    assert_select "input[name='user[password]']"
    assert_select "input[name='user[password_confirmation]']"
    assert_select "section#set-password", text: /has no email address/

    get admin_user_path(@target)
    assert_response :success
    assert_select "section#set-password h2", text: "Set password"
    assert_select "form[action=?]", set_password_admin_user_path(@target)
    assert_select "section#set-password", text: /reset it themselves by email/
  end

  test "an administrator sets an email user's password from the Set password card" do
    sign_in_as @admin

    patch set_password_admin_user_path(@target), params: { user: {
      password: "Chosen1*Pass", password_confirmation: "Chosen1*Pass"
    } }

    assert_redirected_to admin_user_path(@target)
    assert_match(/Password set for 'verified'/, flash[:notice])
    assert @target.reload.authenticate("Chosen1*Pass")
  end

  test "an administrator sets a password for a no-email user from the card and signs out their sessions" do
    target = users(:no_email_user)
    old_session = target.sessions.create!(user_agent: "Old browser", ip_address: "127.0.0.1")
    sign_in_as @admin

    patch set_password_admin_user_path(target), params: { user: {
      password: "Chosen1*Pass", password_confirmation: "Chosen1*Pass"
    } }

    assert_redirected_to admin_user_path(target)
    assert_match(/Password set for 'noemail'/, flash[:notice])
    assert target.reload.authenticate("Chosen1*Pass"), "the chosen password should work"
    assert_not Session.exists?(old_session.id), "old sessions are signed out"
  end

  test "setting a password for a no-email user requires a matching password" do
    target = users(:no_email_user)
    sign_in_as @admin

    patch set_password_admin_user_path(target), params: { user: { password: "", password_confirmation: "" } }
    assert_response :unprocessable_entity
    assert_select "li", text: /Password is required/
    assert target.reload.authenticate("Secret1*3*5*"), "the old password stays"

    patch set_password_admin_user_path(target), params: {
      user: { password: "Chosen1*Pass", password_confirmation: "Different1*Pass" }
    }
    assert_response :unprocessable_entity
    assert_select "li", text: /Password confirmation doesn't match/i
    assert target.reload.authenticate("Secret1*3*5*"), "the old password stays"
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

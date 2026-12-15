# frozen_string_literal: true

require "application_system_test_case"

# The self-admin loop in a browser: a user maintains their own account, changes
# their password, and can set a new one from a reset link.
#
# The email *sending* is covered by the controller tests; this proves the pages.
class AccountFlowBrowserTest < ApplicationSystemTestCase
  test "an admin edits their account and changes their own password" do
    user = users(:admin_user)
    sign_in_as user

    visit edit_user_path
    fill_in "Username", with: "admin_renamed"
    click_on "Save changes"
    assert_text "admin_renamed"
    assert_equal "admin_renamed", user.reload.username

    visit edit_password_path
    fill_in "Current password", with: "Secret1*3*5*"
    fill_in "New password", with: "Secret6*4*2*"
    fill_in "Confirm new password", with: "Secret6*4*2*"
    click_on "Update password"

    assert wait_for { user.reload.authenticate("Secret6*4*2*") }, "the new password works"
  end

  test "a member is offered an emailed password link instead of a change form" do
    user = users(:verified_user)
    sign_in_as user

    visit edit_user_path
    assert_text "We'll email you a link to set a new password"
    assert_no_selector "a[href='#{edit_password_path}']"

    click_button "Email me a link"
    assert_text "We've emailed a password link to #{user.email}"

    visit edit_password_path
    assert_current_path edit_user_path
  end

  test "a reset link sets a new password" do
    user = users(:verified_user)
    token = user.generate_token_for(:password_reset)

    visit edit_identity_password_reset_path(sid: token)
    fill_in "New password", with: "Secret6*4*2*"
    fill_in "Confirm new password", with: "Secret6*4*2*"
    click_on "Save new password"

    assert_text(/sign in/i)
    assert wait_for { user.reload.authenticate("Secret6*4*2*") }, "the password was reset"
  end

  test "an expired reset link is refused" do
    user = users(:verified_user)
    token = user.generate_token_for(:password_reset)

    travel 2.hours do
      visit edit_identity_password_reset_path(sid: token)
      assert_text(/invalid/i)
    end
  end

  private

  # Writes finish a moment after the redirect lands; poll instead of sleeping.
  def wait_for(timeout: 5)
    Timeout.timeout(timeout) do
      result = nil
      result = yield until result
      result
    end
  rescue Timeout::Error
    false
  end
end

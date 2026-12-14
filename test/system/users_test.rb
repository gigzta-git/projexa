# frozen_string_literal: true

require "application_system_test_case"

class UsersTest < ApplicationSystemTestCase
  setup do
    @admin = users(:admin_user)
    @user = users(:verified_user)
  end

  test "user signs in and updates account username" do
    # Reuse the shared helper, which waits for the post-sign-in redirect to
    # settle (asserting we've left the sign-in page) before continuing. This
    # avoids a Selenium stale-node error from asserting against the old DOM
    # while Turbo is still swapping the page.
    sign_in_as(@user)

    visit edit_user_path
    fill_in "Username", with: "super_lazza"
    click_on "Save changes"

    # Success toasts were removed; assert on the persisted result instead.
    # Assert the page condition first so Capybara waits for the redirect.
    assert_field "Username", with: "super_lazza"
    assert_equal "super_lazza", @user.reload.username
  end

  test "admin signs in and creates a new user through dashboard" do
    sign_in_as(@admin)

    visit new_admin_user_path
    assert_text "New user"

    fill_in "Username", with: "sarah_connor"
    fill_in "Email", with: "sarah@example.com"
    select "Admin", from: "Role"
    fill_in "Password", with: "Skynet123!"
    fill_in "Confirm password", with: "Skynet123!"

    click_on "Create user"

    # Success toasts were removed; assert the user appears in the list / exists.
    assert_text "sarah_connor"
    assert User.exists?(username: "sarah_connor", email: "sarah@example.com")
    assert User.find_by(username: "sarah_connor").admin?
  end
end

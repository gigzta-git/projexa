# frozen_string_literal: true

require "application_system_test_case"

# The front door. A person with a username and password has to be able to press Sign in
# and land in the app — and a person who mistyped has to be told so on the form.
class SignInFlowTest < ApplicationSystemTestCase
  test "a person signs in with their username and password" do
    admin = users(:admin_user)
    visit sign_in_path

    fill_in "Email or username", with: admin.username
    fill_in "Password", with: "Secret1*3*5*"
    click_button "Sign in"
    complete_two_factor(admin)

    assert_current_path admin_dashboard_path, ignore_query: true
    assert_text "Dashboard"
  end

  test "an email address works just as well as a username" do
    admin = users(:admin_user)
    visit sign_in_path

    fill_in "Email or username", with: admin.email
    fill_in "Password", with: "Secret1*3*5*"
    click_button "Sign in"
    complete_two_factor(admin)

    assert_current_path admin_dashboard_path, ignore_query: true
  end

  test "a wrong password says so on the form, and keeps the form open" do
    visit sign_in_path

    fill_in "Email or username", with: users(:admin_user).username
    fill_in "Password", with: "not-the-password"
    click_button "Sign in"

    # Inline, not only as a toast: this is what the person sees after pressing the button.
    assert_selector "[role=alert]", text: /Email or password is incorrect/i
    assert_current_path /\A#{Regexp.escape(sign_in_path)}/
  end

  test "a visitor sees the landing page and can sign in from the landing link" do
    visit root_path
    assert_selector "h1", text: /Know where the cash lands/
    assert_selector "a", text: "Sign in"

    click_link "Sign in to your account"
    assert_current_path sign_in_path
    assert_selector "input[name='email']"
    assert_button "Sign in"

    click_link "Create an account"
    assert_current_path sign_up_path
  end

  test "someone already signed in is sent into the app rather than the form" do
    admin = users(:admin_user)
    visit sign_in_path
    fill_in "Email or username", with: admin.username
    fill_in "Password", with: "Secret1*3*5*"
    click_button "Sign in"
    complete_two_factor(admin)
    assert_current_path admin_dashboard_path, ignore_query: true

    visit sign_in_path
    assert_no_selector "input[name='password']"
    assert_current_path admin_dashboard_path, ignore_query: true
  end
end

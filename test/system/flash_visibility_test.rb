# frozen_string_literal: true

require "application_system_test_case"

# Flash messages have to survive a real browser. Two cases only show up with
# Turbo in play: a redirect out of a Turbo form is fetched once by Turbo and then
# loaded again by the browser, and a second render used to swallow the message.
class FlashVisibilityTest < ApplicationSystemTestCase
  setup do
    Capybara.reset_sessions!
  end

  test "signing in shows the confirmation" do
    user = users(:verified_user)

    visit sign_in_path
    fill_in "Email or username", with: user.email
    fill_in "Password", with: "Secret1*3*5*"
    click_button "Sign in"

    assert_text "Signed in successfully", wait: 10
  end

  # A message that sits in the flow shoves everything below it down as it appears —
  # on a phone that is the whole screen jumping. It has to float.
  test "the toast floats over the page on a phone instead of pushing it down" do
    resize_to(390, 844) do
    visit sign_in_path
    fill_in "Email or username", with: users(:verified_user).email
    fill_in "Password", with: "Secret1*3*5*"
    click_button "Sign in"

    assert_text "Signed in successfully", wait: 10
    assert_equal "fixed", flash_position
    end
  end

  test "signing out shows the confirmation on the sign-in page" do
    sign_in_as users(:verified_user)

    # The "Signed in" toast sits over the sign-out button until it times out.
    page.execute_script("document.querySelectorAll('#flash-messages button').forEach((b) => b.click())")
    find("button[title='Sign out']").click

    # The redirect lands on the sign-in page; wait for that page before asking
    # anything about its elements, so Capybara isn't looking at the old document.
    assert_current_path sign_in_path, wait: 10
    assert_selector "h1", text: /Sign in/, wait: 10
    assert_text "Signed out successfully", wait: 5
  end

  private

  # The browser is reused between tests, so a phone-sized window has to be handed back
  # or the next test runs against a mobile layout it never asked for.
  def resize_to(width, height)
    window = page.driver.browser.manage.window
    window.resize_to(width, height)
    yield
  ensure
    window&.resize_to(1400, 1400)
  end

  def flash_position
    page.evaluate_script("getComputedStyle(document.getElementById('flash-messages')).position")
  end
end

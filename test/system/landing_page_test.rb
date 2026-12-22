# frozen_string_literal: true

require "application_system_test_case"

# A visitor can submit the early-access interest form from the public landing page.
class LandingPageSystemTest < ApplicationSystemTestCase
  test "a visitor can select a product tour frame with the dots" do
    visit root_path

    assert_selector "article.landing-screen.is-active", text: "Northside project · Balanced"
    assert_selector "button[aria-label='Show Summary screen'][aria-selected='true']"

    find("button[aria-label='Show Trade disciplines screen']").click
    assert_selector "article.landing-screen.is-active", text: "Northside project · Structure"
    assert_selector "article.landing-screen.is-active", text: "2 trades · $450,000"
    assert_selector "button[aria-label='Show Trade disciplines screen'][aria-selected='true']"
    assert_no_selector "article.landing-screen.is-active", text: "Northside project · Balanced"
  end

  test "the product tour auto-advances and resumes after selecting a frame" do
    visit root_path
    assert_selector "article.landing-screen.is-active", text: "Northside project · Balanced"
    assert_selector "article.landing-screen.is-active", text: "Northside project · Structure", wait: 9

    find("button[aria-label='Show Reporting screen']").click
    assert_selector "article.landing-screen.is-active", text: "One source · every report"
    assert_selector "article.landing-screen.is-active", text: /cash flow control/i, wait: 11
  end

  test "a visitor submits the show your interest form" do
    email = "landing-#{SecureRandom.hex(4)}@example.com"
    visit root_path

    assert_selector "h1", text: /Know where the cash lands/
    fill_in "Your name", with: "Landing Visitor"
    fill_in "Email", with: email
    fill_in "Organization", with: "Visitor Builders"
    fill_in "Role", with: "Project manager"
    fill_in "What are you managing?", with: "A commercial project"
    click_button "Show my interest"

    assert_text "Thanks — your interest has been sent"
    assert Interest.exists?(email: email)
  ensure
    Interest.where(email: email).delete_all if email
  end
end

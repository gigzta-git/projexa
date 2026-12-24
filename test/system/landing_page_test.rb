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

  test "a visitor submits the early-access interest form" do
    email = "landing-#{SecureRandom.hex(4)}@example.com"
    visit root_path

    assert_selector "h1", text: /Forecast the cash flow/
    fill_in "Your name", with: "Landing Visitor"
    fill_in "Email", with: email
    fill_in "Organization", with: "Visitor Builders"
    fill_in "Role", with: "Project manager"
    fill_in "What are you managing?", with: "A commercial project"
    complete_altcha
    click_button "Discuss an early-access project"

    assert_text "Thanks — your interest has been sent"
    assert Interest.exists?(email: email)
  ensure
    Interest.where(email: email).delete_all if email
  end

  private

  def complete_altcha
    assert_selector "altcha-widget", visible: true
    deadline = Time.now + 10
    until page.evaluate_script("Boolean(window.customElements && customElements.get('altcha-widget'))")
      raise "ALTCHA widget did not load" if Time.now > deadline
      sleep 0.1
    end

    page.execute_script("document.querySelector('altcha-widget').verify()")

    deadline = Time.now + 20
    loop do
      value = page.evaluate_script(<<~JS)
        (() => {
          const widget = document.querySelector("altcha-widget")
          const input = widget?.querySelector('input[name="altcha"]') ||
                        widget?.shadowRoot?.querySelector('input[name="altcha"]') ||
                        document.querySelector('input[name="altcha"]')
          return input && input.value ? input.value : ""
        })()
      JS
      return value unless value.empty?
      raise "ALTCHA widget did not verify" if Time.now > deadline
      sleep 0.1
    end
  end
end

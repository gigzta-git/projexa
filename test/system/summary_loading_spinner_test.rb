# frozen_string_literal: true

require "application_system_test_case"

# Switching the Summary side fetches the new view through a Turbo Frame. The
# inline spinner must appear on click and stay until the new frame content has
# actually rendered (Turbo's own busy attribute clears before that), and it must
# stay a small component on the screen rather than a full-page overlay.
class SummaryLoadingSpinnerTest < ApplicationSystemTestCase
  setup do
    @admin = users(:admin_user)
    @project = organizations(:acme).projects.create!(name: "Loading spinner #{SecureRandom.hex(3)}", currency: "AUD")
    @structure = @project.trade_disciplines.find_by!(code: "structure")
    trade = @structure.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                      finishes_on: Date.new(2027, 3, 31))
    trade.set_cost!(amount_cents: 600_000_00)
    @cash_flow = @project.cash_flows.create!(name: "Balanced", forecast_stance: "balanced", default: true)
  end

  teardown do
    @project&.destroy
  end

  def slow_down_next_fetch
    page.execute_script(<<~JS)
      (() => {
        const originalFetch = window.fetch
        window.__restoreSummaryFetch = () => { window.fetch = originalFetch }
        window.fetch = (...args) => new Promise((resolve, reject) => {
          setTimeout(() => originalFetch(...args).then(resolve, reject), 600)
        })
      })()
    JS
  end

  test "the spinner is a small inline component beside the title, not a full-screen overlay" do
    sign_in_as @admin
    visit summary_project_cash_flow_path(@project, @cash_flow)

    assert_no_selector ".summary-loading-status", visible: true
    assert_no_selector ".summary-loading-overlay"

    slow_down_next_fetch
    click_link "Baseline"
    assert_selector "#summary-page .summary-loading-status", visible: true, text: "Preparing data…"
    assert_selector "[data-summary-group='side'] a.app-button--primary", text: "Baseline"
    assert_equal "static", page.evaluate_script(
      "getComputedStyle(document.querySelector('.summary-loading-status')).position"
    ), "the loading component should sit in the header, not cover the screen"
    opacity = 1
    40.times do
      opacity = page.evaluate_script(
        "Number(getComputedStyle(document.querySelector('#summary-content')).opacity)"
      )
      break if opacity < 1
      sleep 0.02
    end
    assert_operator opacity, :<, 1, "the grid dims gently while the new side loads"
    assert_equal "none", page.evaluate_script(
      "getComputedStyle(document.querySelector('[data-summary-controls]')).pointerEvents"
    )

    assert_selector "span", text: /baseline as imported/, wait: 5
    assert_no_selector ".summary-loading-status", visible: true
  ensure
    page.execute_script("window.__restoreSummaryFetch && window.__restoreSummaryFetch()") rescue nil
  end

  test "the spinner stays after Turbo clears busy and only goes when the new buttons have rendered" do
    sign_in_as @admin
    visit summary_project_cash_flow_path(@project, @cash_flow)

    slow_down_next_fetch
    click_link "Baseline"

    assert_selector "#summary-page.summary-loading", visible: :all
    assert_selector ".summary-loading-status", visible: true, text: "Preparing data…"
    assert_selector "[data-summary-group='side'] a.app-button--primary", text: "Baseline"
    assert_no_selector "[data-summary-group='side'] a.app-button--primary", text: "Forecast"

    # Turbo clears its own busy attribute as soon as the response arrives — before
    # the large Summary HTML has been parsed and swapped into the frame.
    page.execute_script("document.querySelector('#summary-page').removeAttribute('busy')")
    assert_selector ".summary-loading-status", visible: true, text: "Preparing data…"
    assert_selector "[data-summary-group='side'] a.app-button--primary", text: "Baseline"

    assert_selector "span", text: /baseline as imported/, wait: 5
    assert_no_selector ".summary-loading-status", visible: true
    assert_no_selector "#summary-page.summary-loading", visible: :all
    assert_selector "[data-summary-group='side'] a.app-button--primary", text: "Baseline"
  ensure
    page.execute_script("window.__restoreSummaryFetch && window.__restoreSummaryFetch()") rescue nil
  end

  test "a failed switch puts the old button back and clears the spinner" do
    sign_in_as @admin
    visit summary_project_cash_flow_path(@project, @cash_flow)

    slow_down_next_fetch
    click_link "Baseline"
    assert_selector "[data-summary-group='side'] a.app-button--primary", text: "Baseline"
    assert_selector ".summary-loading-status", visible: true

    page.execute_script("document.dispatchEvent(new CustomEvent('turbo:fetch-request-error'))")

    assert_no_selector ".summary-loading-status", visible: true
    assert_no_selector "#summary-page.summary-loading", visible: :all
    assert_selector "[data-summary-group='side'] a.app-button--primary", text: "Forecast"
  ensure
    page.execute_script("window.__restoreSummaryFetch && window.__restoreSummaryFetch()") rescue nil
  end
end

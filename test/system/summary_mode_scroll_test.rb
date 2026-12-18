# frozen_string_literal: true

require "application_system_test_case"

# Switching Amounts <-> Percentage changes the month column widths, so the grid
# must re-anchor on the month the user is looking at (the current month when the
# page opened there) instead of drifting to another month with the old offset.
class SummaryModeScrollTest < ApplicationSystemTestCase
  setup do
    @admin = users(:admin_user)
    @project = organizations(:acme).projects.create!(name: "Mode scroll #{SecureRandom.hex(3)}", currency: "AUD")
    trade = @project.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "Wide trade", starts_on: Date.current.prev_month(6).beginning_of_month,
      finishes_on: Date.current.next_month(12).end_of_month
    )
    trade.set_cost!(amount_cents: 130_000_00)
    @cash_flow = @project.cash_flows.create!(name: "Balanced", forecast_stance: "balanced", default: true)
  end

  teardown do
    @project&.destroy
  end

  def current_month_metrics
    page.evaluate_script(<<~JS)
      (() => {
        const container = document.querySelector('[data-summary-scroll-target="container"]')
        const target = container.querySelector('[data-current-month]')
        const pinned = Array.from(container.querySelectorAll('[data-pinned-column]'))
          .reduce((sum, el) => sum + el.getBoundingClientRect().width, 0)
        return {
          delta: target.getBoundingClientRect().left - container.getBoundingClientRect().left - pinned,
          scrollLeft: container.scrollLeft,
          text: target.textContent.trim()
        }
      })()
    JS
  end

  def wait_for_current_month_scroll
    60.times do
      metrics = current_month_metrics
      return metrics if metrics["scrollLeft"] > 0 && metrics["delta"].abs < 2
      sleep 0.05
    end
    flunk "the grid never scrolled to the current month"
  end

  test "the summary grid scrolls horizontally on mobile with the columns no longer pinned" do
    sign_in_as @admin

    resize_to(390, 800) do
      visit summary_project_cash_flow_path(@project, @cash_flow)

      metrics = page.evaluate_script(<<~JS)
        (() => {
          const container = document.querySelector('[data-summary-scroll-target="container"]')
          const pinned = container.querySelector('[data-pinned-column]')
          return {
            clientWidth: container.clientWidth,
            scrollWidth: container.scrollWidth,
            overflowX: getComputedStyle(container).overflowX,
            pinnedPosition: getComputedStyle(pinned).position
          }
        })()
      JS

      assert_equal "auto", metrics["overflowX"]
      assert_operator metrics["scrollWidth"], :>, metrics["clientWidth"]
      assert_equal "static", metrics["pinnedPosition"]
    end
  end

  test "switching Amounts and Percentage keeps the current month in the same place" do
    sign_in_as @admin
    visit summary_project_cash_flow_path(@project, @cash_flow)

    opened = wait_for_current_month_scroll
    assert_in_delta 0, opened["delta"], 2

    click_link "Percentage"
    assert_selector "span", text: /percentages/, wait: 5
    percentages = current_month_metrics
    assert_in_delta 0, percentages["delta"], 2,
                    "Percentage should stay anchored on #{opened['text']} (#{percentages.inspect})"

    click_link "Amounts"
    assert_selector "span", text: /amounts in AUD/, wait: 5
    amounts = current_month_metrics
    assert_in_delta 0, amounts["delta"], 2,
                    "Amounts should stay anchored on #{opened['text']} (#{amounts.inspect})"
  end

  private

  def resize_to(width, height)
    original = page.current_window.size
    page.current_window.resize_to(width, height)
    yield
  ensure
    page.current_window.resize_to(*original) if original
  end
end

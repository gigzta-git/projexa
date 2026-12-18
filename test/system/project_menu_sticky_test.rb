# frozen_string_literal: true

require "application_system_test_case"

# On desktop the project menu bar stays pinned under the top app header while a
# project screen scrolls; on mobile the header stays pinned with the menu control.
class ProjectMenuStickyTest < ApplicationSystemTestCase
  setup do
    @admin = users(:admin_user)
    @project = organizations(:acme).projects.create!(name: "Sticky menu #{SecureRandom.hex(3)}", currency: "AUD")
    @structure = @project.trade_disciplines.find_by!(code: "structure")
    12.times do |index|
      trade = @structure.trades.create!(name: "Trade #{index}", starts_on: Date.new(2027, 1, 4),
                                        finishes_on: Date.new(2027, 3, 31))
      trade.set_cost!(amount_cents: 10_000_00)
    end
    @cash_flow = @project.cash_flows.create!(name: "Balanced", forecast_stance: "balanced", default: true)
  end

  teardown do
    @project&.destroy
  end

  def menu_positions
    page.evaluate_script(<<~JS)
      (() => {
        const header = document.querySelector("header").getBoundingClientRect()
        const menu = document.querySelector("[data-project-menu]").getBoundingClientRect()
        const projectHeader = document.querySelector("[data-project-header]").getBoundingClientRect()
        return { headerTop: header.top, headerBottom: header.bottom, menuTop: menu.top, projectHeaderTop: projectHeader.top, scrollY: window.scrollY }
      })()
    JS
  end

  test "the project menu stays pinned under the top header while Summary scrolls" do
    sign_in_as @admin

    resize_to(1400, 500) do
      visit summary_project_cash_flow_path(@project, @cash_flow)
      page.execute_script("window.scrollTo(0, 300)")
      sleep 0.1
      positions = menu_positions
      assert_operator positions["scrollY"], :>, 0, "the test page should have scrolled"
      assert_in_delta positions["headerBottom"], positions["menuTop"], 2.5,
                      "desktop: the project menu should stay pinned under the top header"
      assert_operator positions["projectHeaderTop"], :<, 0,
                      "the project header text should scroll away above the pinned menu"
      assert_selector "[data-project-menu]", visible: true
    end

    resize_to(390, 700) do
      visit summary_project_cash_flow_path(@project, @cash_flow)
      page.execute_script("window.scrollTo(0, 300)")
      sleep 0.1
      positions = menu_positions
      assert_operator positions["scrollY"], :>, 0, "the test page should have scrolled"
      assert_in_delta 0, positions["headerTop"], 2.5,
                      "mobile: the main header should stay pinned at the top"
      assert_selector "button[aria-label='Open menu']", visible: true
      assert_no_selector "[data-project-menu]", visible: true
    end
  end

  test "the project menu stays pinned on another project screen (Trade disciplines)" do
    sign_in_as @admin

    resize_to(1400, 500) do
      visit project_trade_disciplines_path(@project)
      page.execute_script("window.scrollTo(0, 200)")
      sleep 0.1
      positions = menu_positions
      assert_operator positions["scrollY"], :>, 0, "the test page should have scrolled"
      assert_in_delta positions["headerBottom"], positions["menuTop"], 2.5
      assert_selector "[data-project-menu]", text: "Reporting", visible: true
    end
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

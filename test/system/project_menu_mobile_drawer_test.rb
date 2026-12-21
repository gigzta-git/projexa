# frozen_string_literal: true

require "application_system_test_case"

# On small screens the main header's hamburger opens a slide-out menu with
# Projects as the top item and the current project's navigation below it.
class ProjectMenuMobileDrawerTest < ApplicationSystemTestCase
  setup do
    @admin = users(:admin_user)
    @project = organizations(:acme).projects.create!(name: "Mobile menu #{SecureRandom.hex(3)}", currency: "AUD")
    @structure = @project.trade_disciplines.find_by!(code: "structure")
    trade = @structure.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                      finishes_on: Date.new(2027, 3, 31))
    trade.set_cost!(amount_cents: 10_000_00)
    @cash_flow = @project.cash_flows.create!(name: "Balanced", forecast_stance: "balanced", default: true)
  end

  teardown do
    @project&.destroy
  end

  test "the header hamburger opens and closes the slide-out menu on mobile" do
    sign_in_as @admin

    resize_to(390, 800) do
      visit summary_project_cash_flow_path(@project, @cash_flow)

      assert_selector "button[aria-label='Open menu']", visible: true
      assert_no_selector "#app-menu-panel a", text: "Projects", visible: true

      find("button[aria-label='Open menu']").click
      assert_selector "#app-menu-panel", visible: true
      assert_selector "#app-menu-panel nav[aria-label='Mobile navigation'] a", text: "Projects", visible: true
      assert_equal "Projects", page.evaluate_script(
        "document.querySelector(\"#app-menu-panel nav[aria-label='Mobile navigation'] a\").textContent.trim()"
      )
      assert_selector "#app-menu-panel [data-app-project-links] button[aria-label='Reports menu']", text: "Reporting", visible: true
      assert_selector "button[aria-expanded='true'][aria-label='Open menu']", visible: true

      find("button[aria-label='Close menu']").click
      assert_no_selector "#app-menu-panel a", text: "Projects", visible: true

      find("button[aria-label='Open menu']").click
      page.send_keys(:escape)
      assert_no_selector "#app-menu-panel a", text: "Projects", visible: true
    end
  end

  test "desktop keeps the top navigation and project links inline with no hamburger" do
    sign_in_as @admin

    resize_to(1400, 800) do
      visit summary_project_cash_flow_path(@project, @cash_flow)

      assert_no_selector "button[aria-label='Open menu']", visible: true
      assert_selector "header nav[aria-label='Main navigation'] a", text: "Projects", visible: true
      assert_selector "[data-project-menu] button[aria-label='Reports menu']", text: "Reporting", visible: true
      assert_no_selector "#app-menu-panel", visible: true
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

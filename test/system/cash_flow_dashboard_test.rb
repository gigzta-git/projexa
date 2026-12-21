# frozen_string_literal: true

require "application_system_test_case"

# The Cash flow control overview is the project landing and shows the chart and
# actions in the browser.
class CashFlowDashboardSystemTest < ApplicationSystemTestCase
  setup do
    @admin = users(:admin_user)
    @project = organizations(:acme).projects.create!(name: "Dashboard system #{SecureRandom.hex(3)}", currency: "AUD")
    trade = @project.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "Formwork", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 3, 31)
    )
    trade.set_cost!(amount_cents: 300_000_00)
    @flow = @project.cash_flows.create!(name: "Balanced", forecast_stance: "balanced", default: true)
  end

  teardown do
    @project&.destroy
  end

  test "the overview renders the cumulative chart and action links" do
    sign_in_as @admin
    visit project_path(@project)

    assert_selector "[data-cash-flow-dashboard] h1", text: "Cash flow control"
    assert_selector "[data-cash-flow-dashboard] svg[role='img']", visible: true
    assert_selector "[data-cash-flow-dashboard] a", text: /Manage delays & variations/, visible: true
    find("[data-cash-flow-dashboard] a", text: /Manage delays & variations/).click
    assert_selector "h1", text: "Cash flow"
  end
end

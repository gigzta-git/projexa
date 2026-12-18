# frozen_string_literal: true

require "application_system_test_case"

# A trade with activities expands its own activities row from both trade lists,
# without leaving the page.
class TradeActivityExpandTest < ApplicationSystemTestCase
  setup do
    @admin = users(:admin_user)
    @project = organizations(:acme).projects.create!(name: "Activity expand #{SecureRandom.hex(3)}", currency: "AUD")
    @discipline = @project.trade_disciplines.find_by(code: "structure")
    @trade = @discipline.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                       finishes_on: Date.new(2027, 3, 31))
    @trade.set_cost!(amount_cents: 600_000_00, spread: "even")
    @trade.trade_activities.create!(name: "Levels 1-2", amount_cents: 240_000_00,
                                    starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 2, 28),
                                    spread: "even")
  end

  teardown do
    @project&.destroy
  end

  test "a trade's activities expand and collapse from the discipline page" do
    sign_in_as @admin
    visit project_trade_discipline_path(@project, @discipline)

    panel = "#trade-activities-#{@trade.id}"
    button = "button[aria-controls='#{panel.delete_prefix('#')}']"

    assert_selector panel, visible: :hidden
    assert_selector button, text: ""

    find(button).click
    assert_selector panel, visible: :visible
    assert_selector "#{panel} li", text: /Levels 1-2/
    assert_selector "#{button}[aria-expanded='true']"
    assert_selector "#{button}[aria-label='Hide activities for Formwork']"

    find(button).click
    assert_selector panel, visible: :hidden
    assert_selector "#{button}[aria-expanded='false']"
    assert_selector "#{button}[aria-label='Show activities for Formwork']"
  end

  test "a trade's activities expand from the Trade disciplines page too" do
    sign_in_as @admin
    visit project_trade_disciplines_path(@project, query: "Formwork")

    panel = "#trade-activities-#{@trade.id}"
    button = "button[aria-controls='#{panel.delete_prefix('#')}']"

    assert_selector panel, visible: :hidden
    find(button).click
    assert_selector panel, visible: :visible
    assert_selector "#{panel} li", text: /Levels 1-2/
  end
end

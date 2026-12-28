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
    @activity = @trade.trade_activities.create!(name: "Levels 1-2", amount_cents: 240_000_00,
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
    assert_selector "#{panel}", text: /Levels 1-2/
    assert_selector "#{button}[aria-expanded='true']"
    assert_selector "#{button}[aria-label='Hide activities for Formwork']"

    find(button).click
    assert_selector panel, visible: :hidden
    assert_selector "#{button}[aria-expanded='false']"
    assert_selector "#{button}[aria-label='Show activities for Formwork']"
  end

  test "a trade's activities expand from the Trade disciplines page too" do
    sign_in_as @admin
    visit project_trade_disciplines_path(@project, query: @discipline.name)

    panel = "#trade-activities-#{@trade.id}"
    button = "button[aria-controls='#{panel.delete_prefix('#')}']"

    assert_selector panel, visible: :hidden
    find(button).click
    assert_selector panel, visible: :visible
    assert_selector "#{panel}", text: /Levels 1-2/
    activity_path = edit_project_trade_activity_path(@project, @trade, @activity)
    assert_selector "#{panel} a[href^='#{activity_path}']", text: "Levels 1-2"
  end

  test "returning to Trade disciplines remembers the expanded discipline and trade activities" do
    sign_in_as @admin
    visit project_trade_disciplines_path(@project)

    details_selector = "details[data-discipline-id='#{@discipline.id}']"
    panel = "#trade-activities-#{@trade.id}"
    button = "button[aria-controls='#{panel.delete_prefix('#')}']"

    assert_no_selector "#{details_selector}[open]"
    find("#{details_selector} summary").click
    assert_selector "#{details_selector}[open]"
    find(button).click
    assert_selector panel, visible: :visible

    click_link "Formwork"
    assert_selector "a[aria-label='Back'][href='#{project_trade_disciplines_path(@project)}']"
    find("a[aria-label='Back']").click

    assert_selector "#{details_selector}[open]"
    assert_selector panel, visible: :visible
    assert_selector "#{button}[aria-expanded='true']"
  end

  test "row action buttons expand the trade and open the right panel" do
    empty = @discipline.trades.create!(name: "Precast", starts_on: Date.new(2027, 1, 4),
                                       finishes_on: Date.new(2027, 3, 31))
    empty.set_cost!(amount_cents: 100_000_00, spread: "even")
    programme = @project.activities.create!(name: "Pour 1", starts_on: Date.new(2027, 1, 4),
                                            finishes_on: Date.new(2027, 2, 28), outline_level: 2)
    empty.activity_links.create!(activity: programme, origin: "manual")
    sign_in_as @admin
    visit project_trade_disciplines_path(@project, query: @discipline.name)

    panel = "#trade-activities-#{empty.id}"
    assert_selector panel, visible: :hidden

    find("button[aria-label='Add activity'][data-details-toggle-id-value='trade-add-activity-#{empty.id}']").click
    assert_selector panel, visible: :visible
    assert_selector "details#trade-add-activity-#{empty.id}[open]"
    assert_no_selector "details#trade-upload-breakdown-#{empty.id}[open]"

    find("details#trade-add-activity-#{empty.id} button", text: "Close").click
    assert_no_selector "details#trade-add-activity-#{empty.id}[open]"

    find("button[aria-label='Upload trade breakdown'][data-details-toggle-id-value='trade-upload-breakdown-#{empty.id}']").click
    assert_selector panel, visible: :visible
    assert_selector "details#trade-upload-breakdown-#{empty.id}[open]"
    assert_no_selector "details#trade-add-activity-#{empty.id}[open]"
  end
end

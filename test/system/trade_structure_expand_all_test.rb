# frozen_string_literal: true

require "application_system_test_case"

# The Trade structure page's Expand all button opens every discipline and flips to
# Collapse all, so the whole structure can be scanned in one click.
class TradeStructureExpandAllTest < ApplicationSystemTestCase
  setup do
    @admin = users(:admin_user)
    @project = organizations(:acme).projects.create!(name: "Expand all test #{SecureRandom.hex(3)}", currency: "AUD")
  end

  teardown do
    @project&.destroy
  end

  test "Expand all opens every discipline and toggles to Collapse all" do
    sign_in_as @admin
    visit project_trade_disciplines_path(@project)

    assert_selector "details:not([open])", count: 9
    assert_button "Expand all"

    click_button "Expand all"

    assert_selector "details[open]", count: 9
    assert_selector "details:not([open])", count: 0
    assert_button "Collapse all"

    click_button "Collapse all"

    assert_selector "details[open]", count: 0
    assert_button "Expand all"
  end
end

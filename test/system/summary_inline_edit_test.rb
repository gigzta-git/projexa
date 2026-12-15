# frozen_string_literal: true

require "application_system_test_case"

# Click a Baseline cell in the Summary grid, type an amount and press Enter: the
# Turbo Stream swaps the grid in place with the new row total and totals.
class SummaryInlineEditTest < ApplicationSystemTestCase
  setup do
    @admin = users(:admin_user)
    @project = organizations(:acme).projects.create!(name: "Inline grid #{SecureRandom.hex(3)}", currency: "AUD")
    trade = @project.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "Formwork", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 4, 30)
    )
    trade.set_cost!(amount_cents: 600_000_00)
  end

  teardown do
    @project&.destroy
  end

  test "clicking a Baseline cell, typing a value and pressing Enter saves the month in place" do
    sign_in_as @admin
    visit summary_project_path(@project, side: "baseline")

    find("button[title='Click to edit Feb 2027']").click
    assert_selector "input[aria-label='Formwork Feb 2027 amount']", visible: true
    find("input[aria-label='Formwork Feb 2027 amount']").set("140000")
    find("input[aria-label='Formwork Feb 2027 amount']").send_keys(:enter)

    assert_text "$140,000.00", wait: 5
    assert_text "$590,000.00", wait: 5
    assert_current_path summary_project_path(@project, side: "baseline")
    assert_selector "td.summary-cell-edited", text: /\$140,000\.00/
    assert_no_selector "input[aria-label='Formwork Feb 2027 amount']", visible: :visible
    # Keyboard focus comes back to the edited cell without moving the page.
    assert_equal "Click to edit Feb 2027",
                 page.evaluate_script("document.activeElement && document.activeElement.getAttribute('title')")
  end

  test "leaving a cell without changing it deselects it with no request" do
    sign_in_as @admin
    visit summary_project_path(@project, side: "baseline")

    find("button[title='Click to edit Feb 2027']").click
    assert_selector "input[aria-label='Formwork Feb 2027 amount']", visible: true

    find("h1", text: "Summary").click
    assert_no_selector "input[aria-label='Formwork Feb 2027 amount']", visible: :visible
    assert_text "$600,000.00"
  end
end

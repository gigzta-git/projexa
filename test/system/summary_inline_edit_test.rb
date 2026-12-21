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
    visit summary_project_path(@project, side: "baseline", cells: "amount")

    find("button[title='Click to edit Feb 2027']").click
    assert_selector "input[aria-label='Formwork Feb 2027 amount']", visible: true
    find("input[aria-label='Formwork Feb 2027 amount']").set("140000")
    find("input[aria-label='Formwork Feb 2027 amount']").send_keys(:enter)

    assert_text "$140,000.00", wait: 5
    assert_text "$600,000.00", wait: 5
    assert_current_path summary_project_path(@project, side: "baseline", cells: "amount")
    assert_selector "td.summary-cell-edited", text: /\$140,000\.00/
    assert_no_selector "input[aria-label='Formwork Feb 2027 amount']", visible: :visible
    # Keyboard focus comes back to the edited cell without moving the page.
    assert_equal "Click to edit Feb 2027",
                 page.evaluate_script("document.activeElement && document.activeElement.getAttribute('title')")
  end

  test "clicking a Baseline cell inside a cash flow's Summary saves the month in place" do
    cash_flow = @project.cash_flows.create!(name: "First", forecast_stance: "balanced")
    sign_in_as @admin
    visit summary_project_cash_flow_path(@project, cash_flow, side: "baseline", cells: "amount")

    find("button[title='Click to edit Feb 2027']").click
    assert_selector "input[aria-label='Formwork Feb 2027 amount']", visible: true
    find("input[aria-label='Formwork Feb 2027 amount']").set("140000")
    find("input[aria-label='Formwork Feb 2027 amount']").send_keys(:enter)

    assert_text "$140,000.00", wait: 5
    assert_text "$600,000.00", wait: 5
    assert_current_path summary_project_cash_flow_path(@project, cash_flow, side: "baseline", cells: "amount")
    assert_equal 600_000_00, @project.trades.find_by!(name: "Formwork").reload.total_cents
  end

  test "clicking a Forecast cell edits the plan and updates the forecast in place" do
    cash_flow = @project.cash_flows.create!(name: "First", forecast_stance: "balanced")
    sign_in_as @admin
    visit summary_project_cash_flow_path(@project, cash_flow, cells: "amount")

    find("button[title='Click to edit Feb 2027']").click
    assert_selector "input[aria-label='Formwork Feb 2027 amount']", visible: true
    find("input[aria-label='Formwork Feb 2027 amount']").set("140000")
    find("input[aria-label='Formwork Feb 2027 amount']").send_keys(:enter)

    assert_text "$140,000.00", wait: 5
    assert_text "$600,000.00", wait: 5
    assert_current_path summary_project_cash_flow_path(@project, cash_flow, cells: "amount")
    assert_equal 600_000_00, @project.trades.find_by!(name: "Formwork").reload.total_cents
  end

  test "the Summary opens scrolled to the current calendar month" do
    wide = @project.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "Wide trade", starts_on: Date.current.prev_month(6).beginning_of_month,
      finishes_on: Date.current.next_month(12).end_of_month
    )
    wide.set_cost!(amount_cents: 130_000_00)
    sign_in_as @admin
    visit summary_project_path(@project, side: "baseline", cells: "amount")

    scroll_left = 0
    60.times do
      scroll_left = page.evaluate_script(
        "document.querySelector('[data-summary-scroll-target=\"container\"]').scrollLeft"
      )
      break if scroll_left > 0
      sleep 0.05
    end
    assert_operator scroll_left, :>, 0, "the grid should have scrolled to the current month"

    metrics = page.evaluate_script(<<~JS)
      (() => {
        const container = document.querySelector('[data-summary-scroll-target="container"]')
        const target = container.querySelector('[data-current-month]')
        const pinned = Array.from(container.querySelectorAll('[data-pinned-column]'))
          .reduce((sum, el) => sum + el.getBoundingClientRect().width, 0)
        const delta = target.getBoundingClientRect().left - container.getBoundingClientRect().left - pinned
        return { delta, pinned, scrollLeft: container.scrollLeft, targetText: target.textContent.trim() }
      })()
    JS
    assert_in_delta 0, metrics["delta"], 2,
                    "the current month header should sit just right of the pinned columns (#{metrics.inspect})"
  end

  test "switching Forecast and Baseline swaps the content in place and keeps the grid scroll" do
    cash_flow = @project.cash_flows.create!(name: "First", forecast_stance: "balanced")
    wide = @project.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "Wide trade", starts_on: Date.current.prev_month(6).beginning_of_month,
      finishes_on: Date.current.next_month(12).end_of_month
    )
    wide.set_cost!(amount_cents: 130_000_00)
    sign_in_as @admin
    visit summary_project_cash_flow_path(@project, cash_flow, side: "baseline", cells: "amount")

    container = find("[data-summary-scroll-target='container']")
    page.execute_script("document.querySelector('[data-summary-scroll-target=\"container\"]').scrollLeft = 200")
    assert_equal 200, container.evaluate_script("this.scrollLeft")
    page.execute_script("window.__summaryMarker = 'kept'")

    click_link "Forecast"
    assert_selector "span", text: /forecast · amounts/, wait: 5
    assert_current_path summary_project_cash_flow_path(@project, cash_flow)
    assert_equal "kept", page.evaluate_script("window.__summaryMarker"),
                 "the side switch should update the Summary in place (Turbo Frame), not reload the page"
    assert_equal 200, page.evaluate_script(
      "document.querySelector('[data-summary-scroll-target=\"container\"]').scrollLeft"
    ), "the grid keeps its horizontal scroll across the side switch"
    assert_current_path summary_project_cash_flow_path(@project, cash_flow)
  end

  test "editing a Percentage cell submits only after the value changes" do
    sign_in_as @admin
    visit summary_project_path(@project, side: "baseline", cells: "percent")

    find("button[title='Click to edit Feb 2027']").click
    input = find("input[aria-label='Formwork Feb 2027 percentage']")
    assert_equal "25", input.value

    input.set("20")
    assert_selector "input[aria-label='Formwork Feb 2027 percentage']", visible: true
    assert_equal "20", input.value
    assert_equal 600_000_00, @project.trades.find_by!(name: "Formwork").reload.total_cents

    input.send_keys(:enter)
    assert_text "20%", wait: 5
    assert_no_selector "input[aria-label='Formwork Feb 2027 percentage']", visible: :visible
    assert_selector "td.summary-cell-edited", text: /20%/
    assert_equal 600_000_00, @project.trades.find_by!(name: "Formwork").reload.total_cents

    visit summary_project_path(@project, side: "baseline", cells: "amount")
  end

  test "an invalid amount shows an inline error and is not submitted" do
    sign_in_as @admin
    visit summary_project_path(@project, side: "baseline", cells: "amount")

    find("button[title='Click to edit Feb 2027']").click
    cell = "td#summary-cell-#{@project.trades.find_by!(name: "Formwork").id}-2027-02-01"
    input = find("input[aria-label='Formwork Feb 2027 amount']")
    input.set("12abc")
    input.send_keys(:enter)

    assert_selector "#{cell} [data-inline-cell-target='error']", visible: true, text: /valid amount/
    assert_selector "input[aria-label='Formwork Feb 2027 amount']", visible: true
    assert_equal 600_000_00, @project.trades.find_by!(name: "Formwork").reload.total_cents

    input.set("140000")
    assert_no_selector "#{cell} [data-inline-cell-target='error']", visible: true
    input.send_keys(:enter)
    assert_text "$140,000.00", wait: 5
  end

  test "an invalid percentage shows an inline error and is not submitted" do
    sign_in_as @admin
    visit summary_project_path(@project, side: "baseline", cells: "percent")

    find("button[title='Click to edit Feb 2027']").click
    cell = "td#summary-cell-#{@project.trades.find_by!(name: "Formwork").id}-2027-02-01"
    input = find("input[aria-label='Formwork Feb 2027 percentage']")
    input.set("150%")
    input.send_keys(:enter)

    assert_selector "#{cell} [data-inline-cell-target='error']", visible: true, text: /between 0 and 100/
    assert_selector "input[aria-label='Formwork Feb 2027 percentage']", visible: true
    assert_equal 600_000_00, @project.trades.find_by!(name: "Formwork").reload.total_cents

    input.set("20")
    assert_no_selector "#{cell} [data-inline-cell-target='error']", visible: true
    input.send_keys(:enter)
    assert_text "20%", wait: 5

    visit summary_project_path(@project, side: "baseline", cells: "amount")
  end

  test "an amount above the trade total shows an inline error and valid increases balance within the trade total" do
    sign_in_as @admin
    formwork = @project.trades.find_by!(name: "Formwork")
    visit summary_project_path(@project, side: "baseline", cells: "amount")

    find("tr#summary-trade-#{formwork.id} button[title='Click to edit Feb 2027']").click
    cell = "td#summary-cell-#{formwork.id}-2027-02-01"
    input = find("input[aria-label='Formwork Feb 2027 amount']")
    input.set("700000")
    input.send_keys(:enter)

    assert_selector "#{cell} [data-inline-cell-target='error']", visible: true, text: /exceed the trade's total/
    assert_selector "input[aria-label='Formwork Feb 2027 amount']", visible: true
    assert_equal 600_000_00, formwork.reload.total_cents

    input.set("210000")
    assert_no_selector "#{cell} [data-inline-cell-target='error']", visible: true
    input.send_keys(:enter)
    assert_text "$210,000.00", wait: 5
    assert_text "$130,000.00", wait: 5
    assert_equal 600_000_00, formwork.reload.total_cents
  end

  test "a percentage above the trade total shows an inline error and is not submitted" do
    second = @project.trade_disciplines.find_by!(code: "structure").trades.create!(
      name: "Prelims", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 1, 31)
    )
    second.set_cost!(amount_cents: 100_000_00)
    sign_in_as @admin
    visit summary_project_path(@project, side: "baseline", cells: "percent")

    formwork = @project.trades.find_by!(name: "Formwork")
    find("tr#summary-trade-#{formwork.id} button[title='Click to edit Feb 2027']").click
    cell = "td#summary-cell-#{formwork.id}-2027-02-01"
    input = find("input[aria-label='Formwork Feb 2027 percentage']")
    input.set("90")
    input.send_keys(:enter)

    assert_selector "#{cell} [data-inline-cell-target='error']", visible: true, text: /exceed the trade's total/
    assert_selector "input[aria-label='Formwork Feb 2027 percentage']", visible: true
    assert_equal 600_000_00, @project.trades.find_by!(name: "Formwork").reload.total_cents

    visit summary_project_path(@project, side: "baseline", cells: "amount")
  end

  test "leaving a cell without changing it deselects it with no request" do
    sign_in_as @admin
    visit summary_project_path(@project, side: "baseline", cells: "amount")

    find("button[title='Click to edit Feb 2027']").click
    assert_selector "input[aria-label='Formwork Feb 2027 amount']", visible: true

    find("h1", text: "Summary").click
    assert_no_selector "input[aria-label='Formwork Feb 2027 amount']", visible: :visible
    assert_text "$600,000.00"
  end
end

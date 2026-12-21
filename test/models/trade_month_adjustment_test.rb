# frozen_string_literal: true

require "test_helper"

# Adjusting one month of a trade's cash (the Summary grid's inline edit): only that
# month changes, a single on-date lump converts to monthly rows, and zero clears it.
class TradeMonthAdjustmentTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Month adjust #{SecureRandom.hex(3)}")
    @structure = @project.trade_disciplines.find_by!(code: "structure")
    @trade = @structure.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                       finishes_on: Date.new(2027, 4, 30))
    @trade.set_cost!(amount_cents: 600_000_00) # 150k Jan-Apr
  end

  def monthly(trade = @trade)
    trade.trade_costs.joins(:project_period).order("project_periods.starts_on")
         .pluck("project_periods.starts_on", :amount_cents).to_h
  end

  test "changing one month leaves the other months and updates the total" do
    @trade.adjust_month!(month: Date.new(2027, 2, 1), amount_cents: 140_000_00)

    assert_equal({ Date.new(2027, 1, 1) => 150_000_00, Date.new(2027, 2, 1) => 140_000_00,
                   Date.new(2027, 3, 1) => 150_000_00, Date.new(2027, 4, 1) => 150_000_00 }, monthly)
    assert_equal 590_000_00, @trade.reload.total_cents
  end

  test "setting a month to an amount when the trade has none there creates that month" do
    @trade.adjust_month!(month: Date.new(2027, 5, 1), amount_cents: 20_000_00)

    assert_equal 20_000_00, monthly[Date.new(2027, 5, 1)]
    assert_equal 620_000_00, @trade.reload.total_cents
  end

  test "zero clears that month's cost" do
    @trade.adjust_month!(month: Date.new(2027, 3, 1), amount_cents: 0)

    assert_nil monthly[Date.new(2027, 3, 1)]
    assert_equal 3, @trade.trade_costs.count
    assert_equal 450_000_00, @trade.reload.total_cents
  end

  test "a negative adjustment is allowed and lowers the total" do
    @trade.adjust_month!(month: Date.new(2027, 2, 1), amount_cents: -10_000_00)

    assert_equal(-10_000_00, monthly[Date.new(2027, 2, 1)])
    assert_equal 440_000_00, @trade.reload.total_cents
  end

  test "a single on-date lump converts to monthly rows, keeping its own month" do
    lump = @structure.trades.create!(name: "Insurance", starts_on: Date.new(2027, 1, 4),
                                     finishes_on: Date.new(2027, 4, 30))
    lump.set_cost!(amount_cents: 45_000_00, spread: "on_date", occurs_on: Date.new(2027, 3, 15))
    assert_equal [ "project_total" ], lump.trade_costs.pluck(:basis)

    lump.adjust_month!(month: Date.new(2027, 2, 1), amount_cents: 10_000_00)

    lump.reload
    assert_equal [ "monthly" ], lump.trade_costs.pluck(:basis).uniq
    assert_equal({ Date.new(2027, 2, 1) => 10_000_00, Date.new(2027, 3, 1) => 45_000_00 }, monthly(lump))
    assert_equal 55_000_00, lump.total_cents
    assert_equal "even", lump.spread, "the trade is no longer a single on-date amount"
  end

  test "balanced adjustment uses available headroom before reducing other months" do
    @trade.adjust_month!(month: Date.new(2027, 2, 1), amount_cents: 100_000_00)
    assert_equal 550_000_00, @trade.reload.total_cents

    @trade.adjust_month!(month: Date.new(2027, 1, 1), amount_cents: 200_000_00, balance_to_budget: true)

    assert_equal({ Date.new(2027, 1, 1) => 200_000_00, Date.new(2027, 2, 1) => 100_000_00,
                   Date.new(2027, 3, 1) => 150_000_00, Date.new(2027, 4, 1) => 150_000_00 }, monthly)
    assert_equal 600_000_00, @trade.reload.total_cents
    assert_not @trade.over_budget?
  end

  test "balanced adjustment reduces the other months proportionally to stay within the budget" do
    @trade.adjust_month!(month: Date.new(2027, 2, 1), amount_cents: 210_000_00, balance_to_budget: true)

    assert_equal({ Date.new(2027, 1, 1) => 130_000_00, Date.new(2027, 2, 1) => 210_000_00,
                   Date.new(2027, 3, 1) => 130_000_00, Date.new(2027, 4, 1) => 130_000_00 }, monthly)
    assert_equal 600_000_00, @trade.reload.total_cents
    assert_not @trade.over_budget?
  end

  test "balanced reduction shares the freed amount proportionally across the other months" do
    @trade.adjust_month!(month: Date.new(2027, 2, 1), amount_cents: 90_000_00, balance_to_budget: true)

    assert_equal({ Date.new(2027, 1, 1) => 170_000_00, Date.new(2027, 2, 1) => 90_000_00,
                   Date.new(2027, 3, 1) => 170_000_00, Date.new(2027, 4, 1) => 170_000_00 }, monthly)
    assert_equal 600_000_00, @trade.reload.total_cents
    assert_not @trade.over_budget?
  end

  test "balanced adjustment rejects an amount above the trade budget and rolls back" do
    result = @trade.adjust_month!(month: Date.new(2027, 2, 1), amount_cents: 610_000_00, balance_to_budget: true)

    assert_equal false, result
    assert_equal({ Date.new(2027, 1, 1) => 150_000_00, Date.new(2027, 2, 1) => 150_000_00,
                   Date.new(2027, 3, 1) => 150_000_00, Date.new(2027, 4, 1) => 150_000_00 }, monthly)
    assert_equal 600_000_00, @trade.reload.total_cents
  end

  test "the trade's original total is its budget; going over flags over_budget_cents" do
    assert_equal 600_000_00, @trade.budget_cents
    assert_not @trade.over_budget?

    @trade.adjust_month!(month: Date.new(2027, 2, 1), amount_cents: 200_000_00)

    @trade.reload
    assert_equal 600_000_00, @trade.budget_cents, "monthly edits keep the budget fixed"
    assert_equal 650_000_00, @trade.total_cents
    assert @trade.over_budget?
    assert_equal 50_000_00, @trade.over_budget_cents

    # Reducing another month back to the budget clears it.
    @trade.adjust_month!(month: Date.new(2027, 3, 1), amount_cents: 100_000_00)
    assert_not @trade.reload.over_budget?
    assert_equal 0, @trade.over_budget_cents
  end

  test "replacing the amount resets the budget to the new total" do
    @trade.set_cost!(amount_cents: 550_000_00)

    assert_equal 550_000_00, @trade.reload.budget_cents
    assert_not @trade.over_budget?
  end

  test "a trade with no budget yet snapshots its pre-edit total on the first cell edit" do
    trade = @structure.trades.create!(name: "Legacy", starts_on: Date.new(2027, 1, 4),
                                      finishes_on: Date.new(2027, 2, 28))
    period_jan = @project.project_periods.find_or_create_by!(starts_on: Date.new(2027, 1, 1))
    period_feb = @project.project_periods.find_or_create_by!(starts_on: Date.new(2027, 2, 1))
    trade.trade_costs.create!(basis: "monthly", project_period: period_jan, amount_cents: 50_000_00)
    trade.trade_costs.create!(basis: "monthly", project_period: period_feb, amount_cents: 50_000_00)
    assert_nil trade.reload.budget_cents

    trade.adjust_month!(month: Date.new(2027, 2, 1), amount_cents: 60_000_00)

    trade.reload
    assert_equal 100_000_00, trade.budget_cents, "the pre-edit total becomes the budget"
    assert_equal 110_000_00, trade.total_cents
    assert trade.over_budget?
    assert_equal 10_000_00, trade.over_budget_cents
  end

  test "editing the lump's own month replaces the lump with that month's new amount" do
    lump = @structure.trades.create!(name: "Insurance", starts_on: Date.new(2027, 1, 4),
                                     finishes_on: Date.new(2027, 4, 30))
    lump.set_cost!(amount_cents: 45_000_00, spread: "on_date", occurs_on: Date.new(2027, 3, 15))

    lump.adjust_month!(month: Date.new(2027, 3, 1), amount_cents: 50_000_00)

    lump.reload
    assert_equal({ Date.new(2027, 3, 1) => 50_000_00 }, monthly(lump))
    assert_equal 50_000_00, lump.total_cents
    assert_equal "even", lump.spread
  end
  test "zero and negative budgets still compare correctly" do
    zero = @structure.trades.create!(name: "Zero budget", starts_on: Date.new(2027, 1, 4),
                                     finishes_on: Date.new(2027, 1, 29))
    zero.set_cost!(amount_cents: 0)
    assert_equal 0, zero.budget_cents
    assert_not zero.over_budget?

    zero.adjust_month!(month: Date.new(2027, 1, 1), amount_cents: 50_000_00)
    assert zero.reload.over_budget?
    assert_equal 50_000_00, zero.over_budget_cents

    credit = @structure.trades.create!(name: "Credit trade", starts_on: Date.new(2027, 1, 4),
                                       finishes_on: Date.new(2027, 2, 28))
    credit.set_cost!(amount_cents: -50_000_00, spread: "on_date", occurs_on: Date.new(2027, 1, 15))
    assert_equal(-50_000_00, credit.budget_cents)
    assert_not credit.over_budget?, "at its negative budget"

    credit.adjust_month!(month: Date.new(2027, 2, 1), amount_cents: 10_000_00)
    assert credit.reload.over_budget?, "a positive month makes the sum less negative than the budget"
    assert_equal 10_000_00, credit.over_budget_cents
  end

  test "editing an imported trade keeps imported origins, adds a new month and tracks its budget" do
    imported = @structure.trades.create!(name: "Imported trade", code: "imported-trade", origin: "imported",
                                         starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 2, 28))
    jan = @project.project_periods.find_or_create_by!(starts_on: Date.new(2027, 1, 1))
    feb = @project.project_periods.find_or_create_by!(starts_on: Date.new(2027, 2, 1))
    imported.trade_costs.create!(basis: "monthly", project_period: jan, amount_cents: 20_000_00, origin: "imported")
    imported.trade_costs.create!(basis: "monthly", project_period: feb, amount_cents: 30_000_00, origin: "imported")
    imported.update_columns(budget_cents: 50_000_00)

    imported.adjust_month!(month: Date.new(2027, 2, 1), amount_cents: 35_000_00)
    imported.adjust_month!(month: Date.new(2027, 3, 1), amount_cents: 10_000_00)

    imported.reload
    assert_equal({ Date.new(2027, 1, 1) => 20_000_00, Date.new(2027, 2, 1) => 35_000_00,
                   Date.new(2027, 3, 1) => 10_000_00 }, monthly(imported))
    assert_equal [ "imported" ], imported.trade_costs.pluck(:origin).uniq, "edits keep the imported origin"
    assert_equal 50_000_00, imported.budget_cents
    assert_equal 65_000_00, imported.total_cents
    assert_equal 15_000_00, imported.over_budget_cents
  end
end

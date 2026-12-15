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
end

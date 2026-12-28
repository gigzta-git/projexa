# frozen_string_literal: true

require "test_helper"

class TradeCostTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Cost test #{SecureRandom.hex(3)}")
    @trade = @project.trade_disciplines.find_by(code: "fit-out").trades.create!(
      name: "Painting", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 2, 26)
    )
    @period = @project.project_periods.create!(starts_on: Date.new(2027, 1, 1))
  end

  test "a monthly amount needs a period and no date" do
    cost = @trade.trade_costs.new(basis: "monthly", amount_cents: 100)

    assert_not cost.valid?
    assert_includes cost.errors[:project_period], "is required for a monthly amount"

    cost.project_period = @period
    assert cost.valid?
  end

  test "a whole-of-project amount needs a date and no period" do
    cost = @trade.trade_costs.new(basis: "project_total", amount_cents: 100)

    assert_not cost.valid?
    assert_includes cost.errors[:occurs_on], "is required for a whole-scope amount"

    cost.occurs_on = Date.new(2027, 2, 1)
    cost.project_period = @period
    assert_not cost.valid?
    assert_includes cost.errors[:project_period], "must be blank for a whole-scope amount"
  end

  test "a period from another cash flow is refused" do
    other = Project.create!(organization: organizations(:acme), name: "Elsewhere #{SecureRandom.hex(3)}")
    foreign_period = other.project_periods.create!(starts_on: Date.new(2027, 1, 1))

    cost = @trade.trade_costs.new(basis: "monthly", project_period: foreign_period, amount_cents: 100)
    assert_not cost.valid?
    assert_includes cost.errors[:project_period], "belongs to another cash flow"
  end

  test "a period is normalised to its month and cannot repeat" do
    same_month = @project.project_periods.new(starts_on: Date.new(2027, 1, 20))

    assert_not same_month.valid?, "January already has a period"
    assert_equal Date.new(2027, 1, 1), same_month.starts_on

    assert_raises(ActiveRecord::RecordInvalid) { @project.project_periods.create!(starts_on: Date.new(2027, 1, 9)) }
  end
end

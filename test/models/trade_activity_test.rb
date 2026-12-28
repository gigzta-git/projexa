# frozen_string_literal: true

require "test_helper"

# A trade's own costed, dated activities: they split the trade's total, never going
# over it, and whatever they leave unclaimed stays on the trade.
class TradeActivityTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Activity test #{SecureRandom.hex(3)}")
    @discipline = @project.trade_disciplines.find_by(code: "structure")
    @trade = @discipline.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                        finishes_on: Date.new(2027, 3, 31))
    @trade.set_cost!(amount_cents: 600_000_00, spread: "even")
  end

  def monthly(trade = @trade)
    trade.trade_costs.monthly.joins(:project_period).order("project_periods.starts_on")
         .pluck("project_periods.starts_on", :amount_cents).to_h
  end

  def add_activity(name, amount, starts_on, finishes_on, spread: "even", occurs_on: nil)
    @trade.trade_activities.create!(name: name, amount_cents: amount, starts_on: starts_on,
                                    finishes_on: finishes_on, spread: spread, occurs_on: occurs_on)
  end

  test "an activity's cost lands in its own months and the rest stays on the trade" do
    add_activity("Levels 1-2", 240_000_00, Date.new(2027, 1, 4), Date.new(2027, 2, 28))

    assert_equal 600_000_00, @trade.reload.total_cents, "the trade's total is unchanged"
    assert_equal 600_000_00, @trade.budget_cents
    assert_equal Date.new(2027, 1, 4), @trade.starts_on, "dates follow the trade's activities"
    assert_equal Date.new(2027, 2, 28), @trade.finishes_on
    # Activity: 120k Jan, 120k Feb. Remainder 360k over the Jan-Feb span: 180k each.
    assert_equal({ Date.new(2027, 1, 1) => 300_000_00, Date.new(2027, 2, 1) => 300_000_00 }, monthly)
  end

  test "a one-date activity is one lump on its date" do
    add_activity("Levels 1-2", 240_000_00, Date.new(2027, 1, 4), Date.new(2027, 2, 28))
    add_activity("Retention release", 60_000_00, Date.new(2027, 3, 1), Date.new(2027, 3, 31),
                 spread: "on_date", occurs_on: Date.new(2027, 3, 15))

    # Activities 300k, remainder 300k over Jan-Mar: 100k each. Jan/Feb carry 120k of
    # activity cash plus 100k remainder; Mar carries 100k remainder plus the 60k lump.
    assert_equal({ Date.new(2027, 1, 1) => 220_000_00, Date.new(2027, 2, 1) => 220_000_00,
                   Date.new(2027, 3, 1) => 100_000_00 }, monthly)
    lump = @trade.trade_costs.lump.sole
    assert_equal Date.new(2027, 3, 15), lump.occurs_on
    assert_equal 60_000_00, lump.amount_cents
    assert_equal 600_000_00, @trade.reload.total_cents
  end

  test "a one-date trade keeps its date for the remainder" do
    @trade.set_cost!(amount_cents: 600_000_00, spread: "on_date", occurs_on: Date.new(2027, 2, 10))
    add_activity("Levels 1-2", 300_000_00, Date.new(2027, 1, 4), Date.new(2027, 3, 31))

    assert_equal 300_000_00, @trade.trade_costs.lump.sole.amount_cents
    assert_equal Date.new(2027, 2, 10), @trade.trade_costs.lump.sole.occurs_on
    assert_equal 600_000_00, @trade.reload.total_cents
  end

  test "an undated activity is saved and keeps its cost on the trade until dates are added" do
    activity = @trade.trade_activities.create!(name: "Awaiting dates", amount_cents: 100_000_00,
                                               spread: "even")

    assert activity.persisted?
    assert_nil activity.starts_on
    assert_nil activity.finishes_on
    assert_equal 600_000_00, @trade.reload.total_cents
    assert_equal({ Date.new(2027, 1, 1) => 200_000_01, Date.new(2027, 2, 1) => 200_000_00,
                   Date.new(2027, 3, 1) => 199_999_99 }, monthly)
    assert_equal 600_000_00, monthly.values.sum

    activity.update!(starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 3, 31))
    assert_equal Date.new(2027, 2, 1), @trade.reload.starts_on
    assert_equal Date.new(2027, 3, 31), @trade.finishes_on
    assert_equal 600_000_00, @trade.total_cents
  end

  test "the trade's dates are the span of its own and linked programme activities" do
    add_activity("Levels 1-2", 100_000_00, Date.new(2027, 2, 1), Date.new(2027, 4, 30))

    assert_equal Date.new(2027, 2, 1), @trade.reload.starts_on
    assert_equal Date.new(2027, 4, 30), @trade.finishes_on

    programme = @project.activities.create!(name: "Setup", starts_on: Date.new(2027, 1, 4),
                                            finishes_on: Date.new(2027, 6, 30))
    @trade.activity_links.create!(activity: programme, origin: "manual")
    assert @trade.apply_activity_dates!
    assert_equal Date.new(2027, 1, 4), @trade.reload.starts_on
    assert_equal Date.new(2027, 6, 30), @trade.finishes_on
  end

  test "activities cannot take the trade over its total" do
    add_activity("Most of it", 500_000_00, Date.new(2027, 1, 4), Date.new(2027, 3, 31))

    over = @trade.trade_activities.new(name: "Too much", amount_cents: 100_000_01,
                                       starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 3, 31),
                                       spread: "even")
    assert_not over.valid?
    assert_match(/more than the trade's total of \$600,000\.00/, over.errors.full_messages.to_sentence)
    assert_not over.save
    assert_equal 600_000_00, @trade.reload.total_cents

    zero = add_activity("Milestone", 0, Date.new(2027, 3, 1), Date.new(2027, 3, 31))
    assert zero.persisted?, "zero-cost activities are allowed"
  end

  test "lowering the trade's total below its activities flags it over and still allows reducing" do
    activity = add_activity("Whole trade", 600_000_00, Date.new(2027, 1, 4), Date.new(2027, 3, 31))
    @trade.update!(budget_cents: 400_000_00)
    @trade.relay_activity_costs!

    assert_equal 600_000_00, @trade.reload.total_cents
    assert @trade.over_budget?
    assert_equal 200_000_00, @trade.over_budget_cents

    extra = @trade.trade_activities.new(name: "More", amount_cents: 1, starts_on: Date.new(2027, 1, 4),
                                        finishes_on: Date.new(2027, 1, 31), spread: "even")
    assert_not extra.valid?, "a trade already over cannot be pushed further over"
    @trade.reload

    activity.update!(amount_cents: 500_000_00)
    assert_equal 500_000_00, @trade.reload.total_cents
    assert @trade.over_budget?

    activity.update!(amount_cents: 400_000_00)
    assert_not @trade.reload.over_budget?
    assert_equal 400_000_00, @trade.total_cents
  end

  test "removing the last activity keeps the trade's total as trade-level money" do
    activity = add_activity("Whole trade", 240_000_00, Date.new(2027, 1, 4), Date.new(2027, 2, 28))

    activity.destroy!

    assert_equal 600_000_00, @trade.reload.total_cents
    assert_equal 600_000_00, @trade.budget_cents
    assert_equal({ Date.new(2027, 1, 1) => 300_000_00, Date.new(2027, 2, 1) => 300_000_00 }, monthly,
                 "the money is back on the trade, spread by its shape over its dates")
  end

  test "an activity needs a name, dates, a spread and a cost that is not negative" do
    activity = @trade.trade_activities.new(amount_cents: 100_00, starts_on: Date.new(2027, 2, 1),
                                           finishes_on: Date.new(2027, 1, 1), spread: "nope")
    assert_not activity.valid?
    messages = activity.errors.full_messages.to_sentence
    assert_match(/Name can't be blank/, messages)
    assert_match(/finish must be on or after its start date/, messages)
    assert_match(/Spread is not included/, messages)

    blank_cost = @trade.trade_activities.new(name: "No cost", amount_cents: nil,
                                             starts_on: Date.new(2027, 1, 1),
                                             finishes_on: Date.new(2027, 1, 31), spread: "even")
    assert_not blank_cost.valid?
    assert_match(/Enter the activity's cost/, blank_cost.errors.full_messages.to_sentence)

    negative = @trade.trade_activities.new(name: "Credit", amount_cents: -1, starts_on: Date.new(2027, 1, 1),
                                           finishes_on: Date.new(2027, 1, 31), spread: "even")
    assert_not negative.valid?
    assert_match(/cannot be negative/, negative.errors.full_messages.to_sentence)
  end
  test "an undated activity falls back to its own cash flow's data date" do
    owner = users(:admin_user)
    other = @project.cash_flows.create!(name: "Other flow", forecast_stance: "balanced", owner: owner)
    other.update_columns(data_date: Date.new(2027, 6, 15))
    trade = other.trade_disciplines.find_by!(code: "structure").trades.create!(name: "Lump", spread: "on_date")
    trade.set_cost!(amount_cents: 100_000_00, spread: "on_date")
    activity = trade.trade_activities.create!(name: "Awaiting dates", amount_cents: 50_000_00, spread: "even")

    assert_equal({ Date.new(2027, 6, 1) => 50_000_00 }, activity.monthly_amounts(other.calendar))
    assert_equal 100_000_00, trade.reload.total_cents
  end

  test "removing one of two activities keeps the remaining activity's cash and returns the rest" do
    first = add_activity("Jan-Feb", 100_000_00, Date.new(2027, 1, 4), Date.new(2027, 2, 28))
    add_activity("Mar", 200_000_00, Date.new(2027, 3, 1), Date.new(2027, 3, 31))
    assert_equal 600_000_00, @trade.reload.total_cents

    first.destroy!

    assert_equal 600_000_00, @trade.reload.total_cents
    assert_equal 600_000_00, @trade.budget_cents
    assert_equal [ "Mar" ], @trade.trade_activities.pluck(:name)
    months = monthly
    assert_equal 600_000_00, months.values.sum
    # Remaining activity 200k stays in March; the other 400k is back on the trade for March.
    assert_equal 600_000_00, months[Date.new(2027, 3, 1)]
    assert_equal Date.new(2027, 3, 1), @trade.reload.starts_on
    assert_equal Date.new(2027, 3, 31), @trade.finishes_on
  end

  test "a one-date activity with only occurs_on lands its cost on that month" do
    activity = @trade.trade_activities.create!(name: "Retention", amount_cents: 100_000_00,
                                               spread: "on_date", occurs_on: Date.new(2027, 2, 15))
    assert activity.persisted?
    assert_equal({ Date.new(2027, 2, 1) => 100_000_00 }, activity.monthly_amounts(@project.calendar))
    assert_equal 600_000_00, @trade.reload.total_cents
  end
end

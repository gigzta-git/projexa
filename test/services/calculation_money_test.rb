# frozen_string_literal: true

require "test_helper"

# The money arithmetic underneath the forecast: splitting a total into whole cents so
# the parts always add back to the whole, and laying a trade's money down across its
# months (even, S-curve, one date) — including when its dates change.
class CalculationMoneyTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Money calc #{SecureRandom.hex(3)}",
                               currency: "AUD", working_days: [ 1, 2, 3, 4, 5 ])
    @structure = @project.trade_disciplines.find_by!(code: "structure")
  end

  def trade(name, starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 6, 30))
    @structure.trades.create!(name: name, starts_on: starts_on, finishes_on: finishes_on)
  end

  # --- MoneySplitter ---------------------------------------------------------

  test "allocate never loses or invents a cent, for any total and weights" do
    [ 1, 7, 100, 99_999, 100_000_01, 72_773_937_52 ].each do |total|
      [ [ 1.0, 2.0, 3.0, 4.0 ], [ 1.0 ] * 41, [ 0.259, 0.481, 0.259 ], [ 3.0, 1.0, 2.0, 7.0, 0.5 ] ].each do |weights|
        parts = MoneySplitter.allocate(total, weights)
        assert_equal weights.size, parts.size
        assert_equal total, parts.sum, "parts must re-add to #{total}"
        assert parts.all? { |part| part.is_a?(Integer) }
      end
    end
  end

  test "allocate gives the leftover cents to the largest remainders, not the first buckets" do
    # 10 across weights 1,1,1 → exact 3.33 each; one leftover cent goes to the first bucket.
    assert_equal [ 4, 3, 3 ], MoneySplitter.allocate(10, [ 1, 1, 1 ])
    # 100 across 1,2,3,4 → exact 10, 20, 30, 40 — no remainder.
    assert_equal [ 10, 20, 30, 40 ], MoneySplitter.allocate(100, [ 1, 2, 3, 4 ])
    # 101 across 1,1,1 → exact 33.67 each; two extra cents go to the first two by tie order.
    assert_equal [ 34, 34, 33 ], MoneySplitter.allocate(101, [ 1, 1, 1 ])
    # Larger fractional parts win: weights 0.9, 0.1 on 10 cents → 9 and 1 exactly.
    assert_equal [ 9, 1 ], MoneySplitter.allocate(10, [ 0.9, 0.1 ])
  end

  test "allocate handles negative totals, zero totals and empty weights" do
    assert_equal [], MoneySplitter.allocate(100, [])
    assert_equal [ 0, 0, 0 ], MoneySplitter.allocate(0, [ 1, 2, 3 ])

    negative = MoneySplitter.allocate(-101, [ 1, 1, 1 ])
    assert_equal(-101, negative.sum)
    assert negative.all?(&:negative?)

    # Weights that sum to zero fall back to an even split rather than dividing by zero.
    assert_equal [ 50, 50 ], MoneySplitter.allocate(100, [ 0.0, 0.0 ])
  end

  test "to_cents reads the money people type and refuses what it cannot" do
    assert_equal 123_456_789, MoneySplitter.to_cents("1,234,567.89")
    assert_equal 100_000, MoneySplitter.to_cents("$1,000")
    assert_equal(-50_000, MoneySplitter.to_cents("-500"))
    assert_equal 0, MoneySplitter.to_cents("0")
    assert_nil MoneySplitter.to_cents(nil)
    assert_nil MoneySplitter.to_cents("")
    assert_nil MoneySplitter.to_cents("-")
    assert_nil MoneySplitter.to_cents("not a number")
  end

  # --- Even spreads -----------------------------------------------------------

  test "an even monthly spread covers every month between the dates and ties to the total to the cent" do
    t = trade("Even trade", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 4, 30))

    t.set_cost!(amount_cents: 100_000_01, spread: "even")

    costs = t.trade_costs.order(:id).to_a
    assert_equal 4, costs.size, "Jan, Feb, Mar, Apr"
    assert_equal [ 25_000_01, 25_000_00, 25_000_00, 25_000_00 ], costs.map(&:amount_cents)
    assert_equal 100_000_01, t.total_cents
    assert_equal %w[monthly], costs.map(&:basis).uniq
    assert_equal "even", t.reload.spread
    assert_equal costs.map(&:project_period_id).sort, @project.project_periods.where(starts_on: Date.new(2027, 1, 1)..Date.new(2027, 4, 1)).pluck(:id).sort
  end

  test "a mid-month start still counts its first month and a mid-month finish its last" do
    t = trade("Short trade", starts_on: Date.new(2027, 3, 25), finishes_on: Date.new(2027, 5, 2))

    t.set_cost!(amount_cents: 30_000_00, spread: "even")

    assert_equal [ Date.new(2027, 3, 1), Date.new(2027, 4, 1), Date.new(2027, 5, 1) ],
                 t.trade_costs.map { |c| c.project_period.starts_on }.sort
    assert_equal 30_000_00, t.total_cents
  end

  test "a spread over a single month puts everything in that month" do
    t = trade("One month", starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28))

    t.set_cost!(amount_cents: 12_345_67, spread: "even")

    assert_equal [ 12_345_67 ], t.trade_costs.map(&:amount_cents)
  end

  test "a trade with no dates gets one whole-of-project amount on its fallback date" do
    t = @structure.trades.create!(name: "No dates")
    t.set_cost!(amount_cents: 50_000_00, spread: "even")

    cost = t.trade_costs.sole
    assert_equal "project_total", cost.basis
    assert_equal 50_000_00, cost.amount_cents
    assert_equal @project.data_date || Date.current, cost.occurs_on
  end

  test "a zero amount clears the money and remembers the spread" do
    t = trade("Cleared")
    t.set_cost!(amount_cents: 40_000_00, spread: "s_curve")

    t.set_cost!(amount_cents: 0, spread: "s_curve")

    assert_equal 0, t.trade_costs.count
    assert_equal 0, t.total_cents
    assert_equal "s_curve", t.reload.spread
  end

  test "a negative trade spreads its credit evenly and still ties to the total" do
    t = trade("Credit", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 3, 31))

    t.set_cost!(amount_cents: -100_000_00, spread: "even")

    amounts = t.trade_costs.order(:id).map(&:amount_cents)
    assert_equal [ -33_333_34, -33_333_33, -33_333_33 ], amounts
    assert_equal(-100_000_00, amounts.sum)
  end

  # --- S-curve spreads --------------------------------------------------------

  test "an S-curve is symmetric, unimodal, and ties to the total to the cent for every month count" do
    (1..24).each do |count|
      starts_on = Date.new(2027, 1, 1)
      finishes_on = starts_on.beginning_of_month + (count - 1).months
      t = trade("Curve #{count}", starts_on: starts_on, finishes_on: finishes_on.end_of_month)
      amount = 1_000_000_00 + count * 37 # awkward cents on purpose

      t.set_cost!(amount_cents: amount, spread: "s_curve")

      amounts = t.trade_costs.order(:id).map(&:amount_cents)
      assert_equal count, amounts.size, "one bucket per month (#{count})"
      assert_equal amount, amounts.sum, "S-curve must tie back to the total (#{count} months)"
      assert amounts.all? { |value| value >= 0 }

      if count >= 3
        peak = amounts.index(amounts.max)
        middle_start = (count * 0.25).floor
        middle_end = count - 1 - middle_start
        middle = count / 2
        assert_includes middle_start..middle_end, peak, "the peak sits in the middle (#{count} months)"
        assert_operator amounts.first, :<, amounts[middle], "slow start (#{count} months)"
        assert_operator amounts.last, :<, amounts[middle], "slow tail (#{count} months)"
        assert_in_delta amounts.first, amounts.last, 1, "symmetric ends (#{count} months)"
      end
    end
  end

  test "an S-curve on two months is an even split and on one month is the whole amount" do
    two = trade("Two curve", starts_on: Date.new(2027, 1, 1), finishes_on: Date.new(2027, 2, 28))
    two.set_cost!(amount_cents: 100_000_00, spread: "s_curve")
    assert_equal [ 50_000_00, 50_000_00 ], two.trade_costs.order(:id).map(&:amount_cents)

    one = trade("One curve", starts_on: Date.new(2027, 5, 1), finishes_on: Date.new(2027, 5, 31))
    one.set_cost!(amount_cents: 12_345_67, spread: "s_curve")
    assert_equal [ 12_345_67 ], one.trade_costs.map(&:amount_cents)
  end

  test "a three-month S-curve carries the middle month more than the ends" do
    t = trade("Three curve", starts_on: Date.new(2027, 1, 1), finishes_on: Date.new(2027, 3, 31))
    t.set_cost!(amount_cents: 100_000_00, spread: "s_curve")

    first, middle, last = t.trade_costs.order(:id).map(&:amount_cents)
    assert_equal 100_000_00, first + middle + last
    assert_operator middle, :>, first
    assert_operator middle, :>, last
    assert_in_delta first, last, 1
  end

  # --- One amount on a date ---------------------------------------------------

  test "one amount on a date is a single whole-scope row on that date" do
    t = trade("Lump")
    t.set_cost!(amount_cents: 250_000_00, spread: "on_date", occurs_on: Date.new(2027, 3, 15))

    cost = t.trade_costs.sole
    assert_equal "project_total", cost.basis
    assert_equal Date.new(2027, 3, 15), cost.occurs_on
    assert_nil cost.project_period_id
    assert_equal 250_000_00, t.total_cents
    assert_equal "on_date", t.reload.spread
  end

  # --- Re-setting and changing dates -----------------------------------------

  test "setting the cost again replaces the money rather than adding to it" do
    t = trade("Replaced")
    t.set_cost!(amount_cents: 100_000_00, spread: "even")
    t.set_cost!(amount_cents: 30_000_00, spread: "even")

    assert_equal 30_000_00, t.reload.total_cents
    assert_equal 6, t.trade_costs.count, "one row per month, not two sets"
  end

  test "re-spreading after the dates change covers the new months and keeps the total to the cent" do
    t = trade("Moved", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 3, 31))
    t.set_cost!(amount_cents: 90_000_00, spread: "even")
    assert_equal 3, t.trade_costs.count

    t.update!(starts_on: Date.new(2027, 5, 1), finishes_on: Date.new(2027, 8, 31))
    t.set_cost!(amount_cents: 90_000_00, spread: "even")

    months = t.trade_costs.map { |cost| cost.project_period.starts_on }.sort
    assert_equal [ Date.new(2027, 5, 1), Date.new(2027, 6, 1), Date.new(2027, 7, 1), Date.new(2027, 8, 1) ], months
    assert_equal 90_000_00, t.reload.total_cents
    assert_equal [ 22_500_00 ] * 4, t.trade_costs.order(:id).map(&:amount_cents)
  end

  test "changing the spread mode re-shapes the same money without changing the total" do
    t = trade("Reshaped", starts_on: Date.new(2027, 1, 1), finishes_on: Date.new(2027, 6, 30))
    t.set_cost!(amount_cents: 600_000_00, spread: "even")
    even = t.trade_costs.order(:id).map(&:amount_cents)

    t.set_cost!(amount_cents: 600_000_00, spread: "s_curve")
    curve = t.trade_costs.order(:id).map(&:amount_cents)

    assert_equal 600_000_00, t.reload.total_cents
    assert_equal even.sum, curve.sum
    assert_not_equal even, curve
    assert_operator curve.first, :<, even.first
    assert_equal "s_curve", t.reload.spread
  end

  test "an unknown spread falls back to the even spread" do
    t = trade("Odd spread")
    t.set_cost!(amount_cents: 60_000_00, spread: "zigzag")

    assert_equal "even", t.reload.spread
    assert_equal 60_000_00, t.total_cents
    assert_equal [ 10_000_00 ] * 6, t.trade_costs.order(:id).map(&:amount_cents)
  end

  test "changing the project's working calendar changes a trade's working day count" do
    t = trade("Calendar trade", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 1, 10))
    monday_to_sunday_five_day = t.working_days # Mon 4 - Sun 10: Mon-Fri = 5 working days

    @project.update!(working_days: [ 1, 2, 3, 4, 5, 6 ])
    assert_equal 6, t.reload.working_days, "a six-day week adds the Saturday"
    assert_equal 5, monday_to_sunday_five_day
  end
  # --- Property-style invariants ---------------------------------------------

  test "allocate keeps the invariant across totals, signs and uneven weights" do
    weights_sets = [
      [ 1.0, 1.0, 1.0 ], [ 1.0, 2.0, 3.0 ], [ 0.0, 1.0, 0.0 ], [ 0.25, 0.25, 0.5 ],
      [ 7.0, 0.1, 2.9, 0.0, 12.5 ], [ 1.0 ] * 7
    ]
    totals = [ -10_001, -101, -1, 0, 1, 7, 101, 10_001, 99_999_99 ]
    totals.each do |total|
      weights_sets.each do |weights|
        parts = MoneySplitter.allocate(total, weights)
        assert_equal weights.size, parts.size
        assert_equal total, parts.sum, "#{total} over #{weights.inspect}"
        assert parts.all? { |p| p.is_a?(Integer) }
        if total.positive?
          assert parts.all? { |p| p >= 0 }, "positive totals never allocate negative cents"
        elsif total.negative?
          assert parts.all? { |p| p <= 0 }, "negative totals never allocate positive cents"
        else
          assert parts.all?(&:zero?)
        end
      end
    end
  end

  test "allocate is symmetric in sign and stable when weights contain zeros" do
    weights = [ 0.0, 3.0, 0.0, 1.0 ]
    positive = MoneySplitter.allocate(10_003, weights)
    negative = MoneySplitter.allocate(-10_003, weights)

    assert_equal positive.map(&:abs), negative.map(&:abs)
    assert_equal 10_003, positive.sum
    assert_equal 0, positive[0]
    assert_equal 0, positive[2]
  end

  test "to_cents rounds half up to whole cents and handles decimals without a leading zero" do
    assert_equal 1, MoneySplitter.to_cents("0.01")
    assert_equal 101, MoneySplitter.to_cents("1.005") # BigDecimal half-up to 100.5 → 101? see rounding below
    assert_equal 10, MoneySplitter.to_cents(".1")
    assert_equal(-1, MoneySplitter.to_cents("-0.01"))
    assert_equal 123_456_789, MoneySplitter.to_cents(" 1,234,567.89 ")
  end
end

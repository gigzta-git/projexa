# frozen_string_literal: true

require "test_helper"

# The forecast: the baseline, and the baseline with the project's recorded delays
# applied. A delay stretches or shifts money; it never adds any.
class CashFlowForecastTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Forecast #{SecureRandom.hex(3)}")
    @structure = @project.trade_disciplines.find_by(code: "structure")
    @periods = {}
    (Date.new(2027, 1, 1)..Date.new(2027, 6, 1)).step(1.month) do |date|
      @periods[date] = @project.project_periods.create!(starts_on: date)
    end
    # $600k over Jan–Jun 2027, $100k a month (in cents: 100_000_00).
    @trade = @structure.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                       finishes_on: Date.new(2027, 6, 30))
    @periods.each_value do |period|
      @trade.trade_costs.create!(basis: "monthly", project_period: period, amount_cents: 100_000_00)
    end
  end

  def forecast = CashFlowForecast.new(@project.reload).call

  # Sums month series into one hash, dropping zero months so it compares to the
  # trade's own series.
  def month_totals(series_list)
    series_list.each_with_object(Hash.new(0)) do |series, total|
      series.each { |month, cents| total[month] += cents }
    end.reject { |_month, cents| cents.zero? }
  end

  test "with no delays the forecast is the baseline" do
    result = forecast

    assert_equal 600_000_00, result.baseline_total_cents
    assert_equal result.baseline_total_cents, result.forecast_total_cents
    assert_equal 0, result.delta_total_cents
    assert_equal 6, result.months.size
    assert_empty result.delayed_rows
  end

  test "a recorded delay stretches a trade without adding cost" do
    @project.delays.create!(starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                            days_lost: 8, scope: "project")
    result = forecast
    row = result.rows.first

    assert_equal 8, row.delay_days
    assert_equal "stretch", row.method
    assert_equal 600_000_00, result.forecast_total_cents, "a delay moves money, it does not add any"
    assert_operator row.new_finish, :>, @trade.finishes_on
    assert_equal 600_000_00, result.forecast_by_month.values.sum
  end

  test "a trade outside the delay window is untouched" do
    other = @structure.trades.create!(name: "FRP", starts_on: Date.new(2027, 5, 3), finishes_on: Date.new(2027, 6, 30))
    other.trade_costs.create!(basis: "monthly", project_period: @periods[Date.new(2027, 5, 1)], amount_cents: 7_000_00)
    @project.delays.create!(starts_on: Date.new(2027, 1, 15), finishes_on: Date.new(2027, 2, 28),
                            days_lost: 6, scope: "project")

    result = forecast
    untouched = result.rows.find { |r| r.trade == other }

    assert_equal 0, untouched.delay_days
    assert_not untouched.delayed?
    assert_equal 7_000_00, untouched.forecast_cents
  end

  test "a discipline-scoped delay touches only that discipline" do
    @project.delays.create!(starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                            days_lost: 5, scope: "discipline", trade_discipline: @structure)
    result = forecast

    assert_equal 5, result.rows.find { |r| r.trade == @trade }.delay_days
  end

  test "a trade-scoped delay touches only that trade" do
    peer = @structure.trades.create!(name: "Concrete", starts_on: Date.new(2027, 1, 4),
                                     finishes_on: Date.new(2027, 6, 30))
    @periods.each_value do |period|
      peer.trade_costs.create!(basis: "monthly", project_period: period, amount_cents: 50_000_00)
    end
    @project.delays.create!(starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                            days_lost: 6, scope: "trade", trade: @trade)

    result = forecast
    rows = result.rows.index_by { |row| row.trade }

    assert_equal 6, rows[@trade].delay_days
    assert_equal 0, rows[peer].delay_days
    assert_not rows[peer].delayed?
    assert_equal 900_000_00, result.forecast_total_cents, "no cost is added"
  end

  test "a trade's own stretch delay overrides a shift asked for by another delay" do
    peer = @structure.trades.create!(name: "Concrete", starts_on: Date.new(2027, 1, 4),
                                     finishes_on: Date.new(2027, 6, 30))
    @periods.each_value do |period|
      peer.trade_costs.create!(basis: "monthly", project_period: period, amount_cents: 50_000_00)
    end
    @project.delays.create!(starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                            days_lost: 5, scope: "project", method: "shift")
    @project.delays.create!(starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                            days_lost: 5, scope: "trade", trade: @trade, method: "stretch")

    rows = forecast.rows.index_by { |row| row.trade }

    assert_equal "shift", rows[peer].method, "the project-wide shift still moves the other trade"
    assert_equal "stretch", rows[@trade].method, "this trade's own stretch keeps its money in its months"
  end

  test "two delays covering a trade add up" do
    @project.delays.create!(starts_on: Date.new(2027, 1, 15), finishes_on: Date.new(2027, 2, 14), days_lost: 4, scope: "project")
    @project.delays.create!(starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 3, 15), days_lost: 2, scope: "project")

    assert_equal 6, forecast.rows.first.delay_days
  end

  test "a shift-style delay moves the money without stretching it" do
    @project.delays.create!(starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                            days_lost: 20, scope: "project", method: "shift")
    result = forecast
    row = result.rows.first

    assert_equal "shift", row.method
    assert_equal 600_000_00, result.forecast_total_cents
    # Twenty working days from 4 Jan lands in February, so January's money moves into it.
    assert_equal 0, result.forecast_by_month[Date.new(2027, 1, 1)]
    # January's money moved into February; February's own moved on to March.
    assert_equal 100_000_00, result.forecast_by_month[Date.new(2027, 2, 1)]
    assert_equal 100_000_00, result.forecast_by_month[Date.new(2027, 7, 1)]
  end

  test "half a day stretches the money by half a day and moves dates by whole days" do
    @project.delays.create!(starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                            days_lost: 2.5, scope: "project")
    result = forecast
    row = result.rows.first
    calendar = ProjectCalendar.new(@project)

    assert_in_delta 2.5, row.delay_days, 0.001
    assert_equal 600_000_00, result.forecast_total_cents
    # Dates are whole days: 2.5 days of lost time moves the finish by 2 working days.
    assert_equal calendar.add_working_days(@trade.finishes_on, 2), row.new_finish
    # The half day still counts in the money: more lands at the new finish than for 2 days.
    tail = row.forecast.keys.max
    @project.delays.destroy_all
    @project.delays.create!(starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                            days_lost: 2, scope: "project")
    two_days = forecast.rows.first
    assert_operator row.forecast[tail], :>, two_days.forecast[two_days.forecast.keys.max]
  end

  test "a whole-scope amount lands in its own month and moves with a shift" do
    @trade.trade_costs.destroy_all
    @trade.trade_costs.create!(basis: "project_total", occurs_on: Date.new(2027, 3, 1), amount_cents: 25_000_00)

    baseline = forecast
    assert_equal 25_000_00, baseline.baseline_by_month[Date.new(2027, 3, 1)]

    @project.delays.create!(starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 3, 31),
                            days_lost: 20, scope: "project", method: "shift")
    shifted = forecast
    assert_equal 25_000_00, shifted.forecast_total_cents
    assert_equal 0, shifted.forecast_by_month[Date.new(2027, 3, 1)]
  end

  test "the baseline is never mutated by a delay inside one month" do
    @project.delays.create!(starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                            days_lost: 2, scope: "project")
    result = forecast

    assert_equal 100_000_00, result.baseline_by_month[Date.new(2027, 2, 1)]
    assert_equal 600_000_00, result.baseline_total_cents
  end

  test "a trade's activities are broken out under it and tie to its forecast" do
    @trade.trade_activities.create!(name: "Levels 1-2", amount_cents: 240_000_00,
                                    starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 2, 28),
                                    spread: "even")
    row = forecast.rows.find { |entry| entry.trade.id == @trade.id }

    assert_equal [ "Levels 1-2" ], row.activity_rows.map { |entry| entry.activity.name }
    assert_equal({ Date.new(2027, 1, 1) => 120_000_00, Date.new(2027, 2, 1) => 120_000_00 },
                 row.activity_rows.first.baseline)
    assert_equal 360_000_00, row.remainder.baseline_cents, "the unclaimed total stays on the trade"

    combined = month_totals(row.activity_rows.map(&:baseline) + [ row.remainder.baseline ])
    assert_equal row.baseline, combined, "the indented rows add up to the trade's baseline"

    forecast_combined = month_totals(row.activity_rows.map(&:forecast) + [ row.remainder.forecast ])
    assert_equal row.forecast, forecast_combined, "and to its forecast"
  end

  test "activity rows follow the trade's delay and still add up to its forecast" do
    @trade.trade_activities.create!(name: "Levels 1-2", amount_cents: 240_000_00,
                                    starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 2, 28),
                                    spread: "even")
    @project.delays.create!(starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                            days_lost: 8, scope: "project", method: "stretch")
    row = forecast.rows.find { |entry| entry.trade.id == @trade.id }

    assert row.delayed?
    assert_not_equal row.baseline, row.activity_rows.first.forecast, "the activity's cash moved with the delay"
    components = row.activity_rows.map(&:forecast) + [ row.remainder.forecast ]
    assert_equal row.forecast, month_totals(components), "the rows tie to the trade's delayed forecast to the cent"
  end

  test "a trade fully covered by its activities has no unallocated row" do
    @trade.trade_activities.create!(name: "Whole trade", amount_cents: 600_000_00,
                                    starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 6, 30),
                                    spread: "even")
    row = forecast.rows.find { |entry| entry.trade.id == @trade.id }

    assert_nil row.remainder
    assert_equal [ "Whole trade" ], row.activity_rows.map { |entry| entry.activity.name }
    assert_equal row.baseline, month_totals(row.activity_rows.map(&:baseline))
  end
end

# The project-level stance: one switch, an explainable projected total.
class ProjectForecastTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Stance #{SecureRandom.hex(3)}")
    @structure = @project.trade_disciplines.find_by(code: "structure")
    @provisional = @project.trade_disciplines.find_by(code: "provisional-sum")
    jan = @project.project_periods.create!(starts_on: Date.new(2027, 1, 1))
    feb = @project.project_periods.create!(starts_on: Date.new(2027, 2, 1))

    trade = @structure.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 2, 26))
    trade.trade_costs.create!(basis: "monthly", project_period: jan, amount_cents: 900_000_00)
    trade.trade_costs.create!(basis: "monthly", project_period: feb, amount_cents: 100_000_00)

    ps = @provisional.trades.create!(name: "Partition and ceilings", starts_on: Date.new(2027, 2, 1),
                                     finishes_on: Date.new(2027, 2, 26))
    ps.trade_costs.create!(basis: "monthly", project_period: feb, amount_cents: 200_000_00)
  end

  test "balanced adds the stance's allowance and counts provisional sums" do
    forecast = ProjectForecast.for(@project, side: :baseline)

    assert_equal 1_200_000_00, forecast.committed_cents
    assert_equal 0, forecast.provisional_cents
    assert_equal 30_000_00, forecast.contingency_cents, "2.5% of 1.2m"
    assert_equal 1_230_000_00, forecast.projected_cents
  end

  test "aggressive drops the allowance and the provisional sums" do
    ensure_cash_flow(@project).update!(forecast_stance: "aggressive")
    forecast = ProjectForecast.for(@project, side: :baseline)

    assert_equal 1_000_000_00, forecast.committed_cents
    assert_equal 200_000_00, forecast.provisional_cents
    assert_equal 0, forecast.contingency_cents
    assert_equal 1_000_000_00, forecast.projected_cents
  end

  test "conservative allows five per cent" do
    ensure_cash_flow(@project).update!(forecast_stance: "conservative")
    forecast = ProjectForecast.for(@project, side: :baseline)

    assert_equal 60_000_00, forecast.contingency_cents
    assert_equal 1_260_000_00, forecast.projected_cents
  end

  test "a custom stance uses the numbers given" do
    ensure_cash_flow(@project).update!(forecast_stance: "custom", contingency_pct: 10, include_provisional_sums: false)
    forecast = ProjectForecast.for(@project, side: :baseline)

    assert_equal 100_000_00, forecast.contingency_cents
    assert_equal 1_100_000_00, forecast.projected_cents
  end

  test "the allowance follows the forecast, not the baseline" do
    @project.delays.create!(starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                            days_lost: 5, scope: "project")
    result = CashFlowForecast.new(@project.reload).call

    baseline = ProjectForecast.for(@project, result: result, side: :baseline)
    forecast = ProjectForecast.for(@project, result: result, side: :forecast)

    assert_equal baseline.projected_cents, forecast.projected_cents,
                 "a delay moves money, it does not change the total the allowance is charged on"
  end
end

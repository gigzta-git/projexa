# frozen_string_literal: true

require "test_helper"

# Recorded delays are time, not cost: every test here checks the money moves in the
# right months, keeps its total to the cent, and re-calculates when the trade's dates
# or the project's working calendar change.
class CalculationDelaysTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Delay calc #{SecureRandom.hex(3)}",
                               currency: "AUD", working_days: [ 1, 2, 3, 4, 5 ])
    @structure = @project.trade_disciplines.find_by!(code: "structure")
    @fit_out = @project.trade_disciplines.find_by!(code: "fit-out")

    @trade = monthly_trade(@structure, "Formwork", 100_000_00)   # 600k, Jan-Jun 2027
    @peer = monthly_trade(@structure, "Concrete", 50_000_00)     # 300k, Jan-Jun 2027
    @other = monthly_trade(@fit_out, "Joinery", 20_000_00)       # 120k, Jan-Jun 2027
  end

  def monthly_trade(discipline, name, amount_cents)
    trade = discipline.trades.create!(name: name, starts_on: Date.new(2027, 1, 4),
                                      finishes_on: Date.new(2027, 6, 30))
    trade.set_cost!(amount_cents: amount_cents, spread: "even")
    trade
  end

  def forecast = CashFlowForecast.new(@project.reload).call

  def row_for(trade, result = forecast)
    result.rows.find { |row| row.trade.id == trade.id }
  end

  def calendar = ProjectCalendar.new(@project.reload)

  def stretch_delay(days:, starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28),
                    scope: "project", method: "stretch", trade: nil, discipline: nil, label: nil)
    @project.delays.create!(kind: "weather", label: label, starts_on: starts_on, finishes_on: finishes_on,
                            days_lost: days, scope: scope, method: method, trade: trade, trade_discipline: discipline)
  end

  # --- Which trades a delay hits ----------------------------------------------

  test "a delay only hits trades whose dates overlap its window, and the window includes its own boundary days" do
    early = @structure.trades.create!(name: "Early Works", starts_on: Date.new(2027, 1, 4),
                                      finishes_on: Date.new(2027, 1, 29))
    early.set_cost!(amount_cents: 50_000_00, spread: "even")

    hit_boundary = stretch_delay(days: 3, starts_on: Date.new(2027, 1, 29), finishes_on: Date.new(2027, 2, 2))
    result = forecast

    assert_equal 3, row_for(@trade, result).delay_days, "the window starts before the trade ends - covered"
    assert_equal 3, row_for(early, result).delay_days, "the window starts on the trade's last day - covered"
    assert_equal 3, row_for(@other, result).delay_days

    hit_boundary.destroy
    stretch_delay(days: 3, starts_on: Date.new(2027, 1, 1), finishes_on: Date.new(2027, 1, 3))
    result = forecast
    assert_equal 0, row_for(@trade, result).delay_days, "a window ending before the trade starts does not hit it"
    assert_equal 0, row_for(early, result).delay_days
    assert_equal result.baseline_total_cents, result.forecast_total_cents
  end

  test "scope decides which trades a delay reaches: all, one discipline, or one trade" do
    stretch_delay(days: 5, scope: "discipline", discipline: @structure)
    result = forecast
    assert_equal 5, row_for(@trade, result).delay_days
    assert_equal 5, row_for(@peer, result).delay_days
    assert_equal 0, row_for(@other, result).delay_days, "a trade in another discipline is untouched"
    assert_equal row_for(@other, result).baseline, row_for(@other, result).forecast

    @project.delays.destroy_all
    stretch_delay(days: 4, scope: "trade", trade: @trade)
    result = forecast
    assert_equal 4, row_for(@trade, result).delay_days
    assert_equal 0, row_for(@peer, result).delay_days, "a sibling trade in the same discipline is untouched"
    assert_equal 0, row_for(@other, result).delay_days
  end

  test "a trade with no dates cannot be hit by a delay" do
    undated = @structure.trades.create!(name: "Undated")
    undated.set_cost!(amount_cents: 10_000_00, spread: "on_date", occurs_on: Date.new(2027, 2, 10))
    stretch_delay(days: 5)

    result = forecast
    assert_equal 5, row_for(@trade, result).delay_days
    assert_equal 0, row_for(undated, result).delay_days
    assert_equal row_for(undated, result).baseline, row_for(undated, result).forecast
  end

  # --- Stretch: the same money over a longer stretch of time ------------------

  test "a stretch moves exactly the added days' worth to the new finish and keeps the total to the cent" do
    stretch_delay(days: 10)
    result = forecast
    row = row_for(@trade, result)
    wd = @trade.working_days
    share = (@trade.total_cents * 10.0 / wd).round

    assert_equal 10, row.delay_days
    assert_equal "stretch", row.method
    assert_equal row.baseline_cents, row.forecast_cents, "a delay never adds or removes cost"
    assert_equal result.baseline_total_cents, result.forecast_total_cents

    tail = calendar.month_of(calendar.add_working_days(@trade.finishes_on, 10))
    assert_equal tail, Date.new(2027, 7, 1), "30 June + 10 working days lands in July"
    assert_equal share, row.forecast[tail]

    keys = row.baseline.keys.sort
    pulled = MoneySplitter.allocate(share, row.baseline.values_at(*keys))
    keys.each_with_index do |month, index|
      assert_equal row.baseline[month] - pulled[index], row.forecast[month], "month #{month.strftime('%b %Y')}"
    end
    assert_equal row.baseline_cents - share, row.forecast.values_at(*keys).sum
    assert_equal row.baseline_cents, keys.sum { |month| row.forecast[month].to_i } + row.forecast[tail].to_i
    assert_equal calendar.add_working_days(@trade.starts_on, 10), row.new_start, "10 working days from 4 Jan stays in January"
    assert_equal calendar.add_working_days(@trade.finishes_on, 10), row.new_finish
  end

  test "a stretch that moves the start into another month shifts the whole curve and re-dates the trade" do
    delay = stretch_delay(days: 60)
    result = forecast
    row = row_for(@trade, result)
    wd = @trade.working_days
    share = (@trade.total_cents * 60.0 / wd).round

    shifted_start = calendar.add_working_days(@trade.starts_on, 60)
    offset = calendar.month_offset(@trade.starts_on, shifted_start)
    assert_operator offset, :>, 0

    assert_equal row.baseline_cents, row.forecast_cents
    assert_equal share, row.forecast[calendar.month_of(calendar.add_working_days(@trade.finishes_on, 60))]
    assert_equal shifted_start, row.new_start
    assert_equal calendar.add_working_days(@trade.finishes_on, 60), row.new_finish
    assert delay.reload
  end

  test "two stretch delays add their days before the money is re-spread" do
    stretch_delay(days: 5, starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28))
    stretch_delay(days: 5, starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 3, 31))
    result = forecast
    row = row_for(@trade, result)
    wd = @trade.working_days
    share = (@trade.total_cents * 10.0 / wd).round

    assert_equal 10, row.delay_days
    assert_equal row.baseline_cents, row.forecast_cents
    assert_equal share, row.forecast[Date.new(2027, 7, 1)]
    assert_equal calendar.add_working_days(@trade.finishes_on, 10), row.new_finish
  end

  test "half-day delays stretch the money by the half day but move the dates by whole working days" do
    stretch_delay(days: 2.5)
    result = forecast
    row = row_for(@trade, result)
    wd = @trade.working_days
    share = (@trade.total_cents * 2.5 / wd).round

    assert_equal 2.5, row.delay_days
    assert_equal row.baseline_cents, row.forecast_cents
    assert_equal share, row.forecast[calendar.month_of(calendar.add_working_days(@trade.finishes_on, 2))]
    assert_equal calendar.add_working_days(@trade.finishes_on, 2), row.new_finish
  end

  test "two half-day delays add to one full day's stretch" do
    stretch_delay(days: 1.5, starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 28))
    stretch_delay(days: 1.0, starts_on: Date.new(2027, 3, 1), finishes_on: Date.new(2027, 3, 31))
    result = forecast
    row = row_for(@trade, result)
    wd = @trade.working_days
    share = (@trade.total_cents * 2.5 / wd).round

    assert_equal 2.5, row.delay_days
    assert_equal share, row.forecast[calendar.month_of(calendar.add_working_days(@trade.finishes_on, 2))]
  end

  test "a zero-day delay changes nothing" do
    stretch_delay(days: 0)
    result = forecast
    row = row_for(@trade, result)

    assert_equal 0, row.delay_days
    assert_nil row.method
    assert_equal row.baseline, row.forecast
    assert_equal result.baseline_total_cents, result.forecast_total_cents
  end

  # --- Shift: the money moves later without stretching ------------------------

  test "a shift moves every month's money by the same month offset and keeps the total" do
    stretch_delay(days: 20, method: "shift")
    result = forecast
    row = row_for(@trade, result)
    shifted_start = calendar.add_working_days(@trade.starts_on, 20)
    offset = calendar.month_offset(@trade.starts_on, shifted_start)

    assert_operator offset, :>, 0
    assert_equal 20, row.delay_days
    assert_equal "shift", row.method
    assert_equal row.baseline_cents, row.forecast_cents
    row.baseline.each do |month, cents|
      assert_equal cents, row.forecast[month >> offset], "month #{month.strftime('%b %Y')} moves by #{offset} months"
    end
    assert_equal shifted_start, row.new_start
    assert_equal calendar.add_working_days(@trade.finishes_on, 20), row.new_finish
    assert_equal result.baseline_total_cents, result.forecast_total_cents
  end

  test "the method is shift only when every delay hitting that trade asks for a shift" do
    # A trade-scoped stretch beside a project-wide shift: this trade stretches...
    stretch_delay(days: 5, scope: "project", method: "shift")
    stretch_delay(days: 5, scope: "trade", trade: @trade, method: "stretch")
    result = forecast

    assert_equal "stretch", row_for(@trade, result).method
    assert_equal "shift", row_for(@peer, result).method, "the other trade only has the shift"

    # ...and the other way round: a trade-scoped shift beside a project-wide stretch.
    @project.delays.destroy_all
    stretch_delay(days: 5, scope: "project", method: "stretch")
    stretch_delay(days: 5, scope: "trade", trade: @peer, method: "shift")
    result = forecast

    assert_equal "stretch", row_for(@trade, result).method
    assert_equal "stretch", row_for(@peer, result).method, "any stretch in the mix means the money stretches"
  end

  # --- Lump sums, S-curves and credits --------------------------------------

  test "a whole-of-project amount shifts by the month offset and stretches its tail share" do
    lump = @structure.trades.create!(name: "Crane", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 1, 29))
    lump.set_cost!(amount_cents: 30_000_00, spread: "on_date", occurs_on: Date.new(2027, 1, 15))

    # The window covers the lump trade (20-29 Jan) and asks for a shift of 20 days.
    stretch_delay(days: 20, method: "shift", starts_on: Date.new(2027, 1, 20), finishes_on: Date.new(2027, 1, 29))
    result = forecast
    row = row_for(lump, result)
    offset = calendar.month_offset(lump.starts_on, calendar.add_working_days(lump.starts_on, 20))
    assert_equal 1, offset
    assert_equal 30_000_00, row.forecast[Date.new(2027, 2, 1)]
    assert_equal 0, row.forecast[Date.new(2027, 1, 1)]
    assert_equal 30_000_00, row.forecast_cents

    @project.delays.destroy_all
    stretch_delay(days: 5, method: "stretch", starts_on: Date.new(2027, 1, 20), finishes_on: Date.new(2027, 1, 29))
    result = forecast
    row = row_for(lump, result)
    wd = lump.working_days
    share = (30_000_00 * 5.0 / wd).round
    tail = calendar.month_of(calendar.add_working_days(lump.finishes_on, 5))
    assert_equal Date.new(2027, 2, 1), tail
    assert_equal 30_000_00 - share, row.forecast[Date.new(2027, 1, 1)]
    assert_equal share, row.forecast[tail]
    assert_equal 30_000_00, row.forecast_cents
  end

  test "an S-curve trade stretches its tail and keeps its total to the cent" do
    curved = @structure.trades.create!(name: "Curved", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 6, 30))
    curved.set_cost!(amount_cents: 600_000_00, spread: "s_curve")
    stretch_delay(days: 8)
    result = forecast
    row = row_for(curved, result)
    wd = curved.working_days
    share = (600_000_00 * 8.0 / wd).round

    assert_equal 600_000_00, row.forecast_cents
    assert_equal share, row.forecast[Date.new(2027, 7, 1)]
    assert_equal 600_000_00 - share, row.forecast.reject { |month, _| month == Date.new(2027, 7, 1) }.values.sum
  end

  test "a negative-cost trade stretches without changing the project total" do
    credit = @structure.trades.create!(name: "Credit", starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 6, 30))
    credit.set_cost!(amount_cents: -60_000_00, spread: "even")
    stretch_delay(days: 10)

    result = forecast
    row = row_for(credit, result)

    assert_equal row.baseline_cents, row.forecast_cents
    assert_equal(-60_000_00, row.forecast_cents)
    assert_equal result.baseline_total_cents, result.forecast_total_cents
    assert row.forecast.values.all?(&:negative?)
  end

  # --- Calendar and date changes ----------------------------------------------

  test "changing the project's working week changes the stretch and the moved dates" do
    stretch_delay(days: 10)
    five_wd = @trade.working_days
    five_day = forecast
    five_day_share = row_for(@trade, five_day).forecast[Date.new(2027, 7, 1)]

    @project.update!(working_days: [ 1, 2, 3, 4, 5, 6 ])
    six_day = forecast
    six_wd = @trade.reload.working_days
    six_share = (@trade.total_cents * 10.0 / six_wd).round
    row = row_for(@trade, six_day)

    assert_operator six_wd, :>, five_wd, "a six-day week has more working days"
    assert_equal six_share, row.forecast[Date.new(2027, 7, 1)]
    assert_equal calendar.add_working_days(@trade.finishes_on, 10), row.new_finish
    assert_not_equal five_day_share, six_share, "a longer working week spreads the 10 days over more days"
    assert_equal six_day.baseline_total_cents, six_day.forecast_total_cents
  end

  test "a project holiday inside the span changes the working days and the stretch share" do
    stretch_delay(days: 10)
    wd_before = @trade.working_days
    before = forecast
    before_share = row_for(@trade, before).forecast[Date.new(2027, 7, 1)]

    @project.project_holidays.create!(occurs_on: Date.new(2027, 3, 15), name: "Show day")
    after = forecast
    after_row = row_for(@trade, after)
    wd_with_holiday = @trade.reload.working_days
    expected_share = (@trade.total_cents * 10.0 / wd_with_holiday).round

    assert_equal wd_before - 1, wd_with_holiday, "the holiday removes one working day"
    assert_equal expected_share, after_row.forecast[Date.new(2027, 7, 1)]
    assert_not_equal before_share, expected_share
    assert_equal after_row.baseline_cents, after_row.forecast_cents
    assert_equal calendar.add_working_days(@trade.finishes_on, 10), after_row.new_finish
  end

  test "moving a trade's dates out of the delay window stops the delay hitting it" do
    stretch_delay(days: 10)
    assert_equal 10, row_for(@trade).delay_days

    @trade.update!(starts_on: Date.new(2027, 7, 1), finishes_on: Date.new(2027, 12, 31))
    result = forecast
    row = row_for(@trade, result)

    assert_equal 0, row.delay_days
    assert_nil row.method
    assert_equal row.baseline, row.forecast
    assert_equal @trade.finishes_on, row.new_finish
    assert_equal result.baseline_total_cents, result.forecast_total_cents
    assert_equal 10, row_for(@peer, result).delay_days, "the peer trade is still covered"
  end

  test "re-dating a trade inside the window recalculates the stretch share and moved dates" do
    stretch_delay(days: 10)
    original_share = row_for(@trade).forecast[Date.new(2027, 7, 1)]

    @trade.update!(starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 3, 31))
    result = forecast
    row = row_for(@trade, result)
    new_wd = @trade.reload.working_days
    new_share = (@trade.total_cents * 10.0 / new_wd).round
    keys = row.baseline.keys.sort
    pulled = MoneySplitter.allocate(new_share, row.baseline.values_at(*keys))
    expected_april = row.baseline[Date.new(2027, 4, 1)] - pulled[keys.index(Date.new(2027, 4, 1))] + new_share

    assert_equal expected_april, row.forecast[Date.new(2027, 4, 1)]
    assert_equal calendar.add_working_days(Date.new(2027, 3, 31), 10), row.new_finish
    assert_equal row.baseline_cents, row.forecast_cents
    assert_not_equal original_share, new_share
  end

  test "a programme re-import that moves a trade's dates changes whether a delay hits it" do
    stretch_delay(days: 5)
    ProgrammeImport.new(project: @project, format: :existing).import_rows([
      { uid: "1", name: "Formwork", level: 1, starts_on: Date.new(2027, 5, 1), finishes_on: Date.new(2027, 5, 31),
        duration_days: nil, percent_complete: 0, milestone: false, summary: false, position: 0 }
    ])
    result = forecast
    assert_equal 0, row_for(@trade, result).delay_days, "the trade is now in May, clear of the February delay"
    assert_equal result.baseline_total_cents, result.forecast_total_cents

    ProgrammeImport.new(project: @project, format: :existing).import_rows([
      { uid: "1", name: "Formwork", level: 1, starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 2, 26),
        duration_days: nil, percent_complete: 0, milestone: false, summary: false, position: 0 }
    ])
    result = forecast
    assert_equal 5, row_for(@trade, result).delay_days, "back in the window, the delay applies again"
    assert_equal result.baseline_total_cents, result.forecast_total_cents
  end

  # --- The forecast adds up -----------------------------------------------------

  test "the monthly forecast always adds back to the baseline total, with every delay combination" do
    stretch_delay(days: 5, method: "shift", scope: "project")
    stretch_delay(days: 3, method: "stretch", scope: "discipline", discipline: @structure)
    stretch_delay(days: 2.5, method: "stretch", scope: "trade", trade: @other)

    result = forecast

    assert_equal result.baseline_total_cents, result.forecast_total_cents
    assert_equal result.baseline_total_cents, result.forecast_by_month.values.sum
    assert_equal result.baseline_total_cents, result.baseline_by_month.values.sum
    assert_equal result.forecast_total_cents - result.baseline_total_cents, result.delta_total_cents
    assert_equal 0, result.delta_total_cents
    assert_equal 3, result.rows.count { |row| row.delay_days.positive? }
    # Every trade takes the 5 project days; the two structure trades add the 3
    # discipline days, and the fit-out trade adds its own 2.5 trade days.
    assert_equal 23.5, result.delay_days
  end

  test "delays never change the project's projected total at completion" do
    plain = ProjectForecast.for(@project.reload, side: :forecast)
    plain_baseline = ProjectForecast.for(@project.reload, side: :baseline)

    stretch_delay(days: 12)
    with_delay = ProjectForecast.for(@project.reload, side: :forecast)

    assert_equal plain.projected_cents, with_delay.projected_cents
    assert_equal plain.committed_cents, with_delay.committed_cents
    assert_equal plain.contingency_cents, with_delay.contingency_cents
    assert_equal plain_baseline.projected_cents, plain.projected_cents
  end
end

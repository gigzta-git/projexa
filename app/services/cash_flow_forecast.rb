# frozen_string_literal: true

# The project's cash by month: the baseline as imported, and the forecast once the
# project's recorded delays are applied. Nothing is stored — a delay is a fact on the
# project, and the forecast is calculated from the trade structure and those events.
#
# A delay never adds cost: it stretches (the same money over a longer duration) or
# shifts (the money moves later). "Stretch" keeps the imported shape and moves only
# the added days' worth of money to the end, so a lump like a preliminaries month stays
# where the client put it.
class CashFlowForecast
  Row = Struct.new(:trade, :baseline, :forecast, :new_start, :new_finish, :delay_days, :method, keyword_init: true) do
    def baseline_cents = baseline.values.sum
    def forecast_cents = forecast.values.sum
    def delta_cents = forecast_cents - baseline_cents
    def delayed? = delay_days.to_f.positive?
    def delta_days = delay_days.to_f
    def starts_on = trade.starts_on
    def finishes_on = trade.finishes_on
  end

  Result = Struct.new(:rows, :months, keyword_init: true) do
    def baseline_by_month = @baseline_by_month ||= rollup(:baseline)
    def forecast_by_month = @forecast_by_month ||= rollup(:forecast)
    def delta_by_month = months.to_h { |m| [ m, forecast_by_month[m] - baseline_by_month[m] ] }
    def baseline_total_cents = rows.sum(&:baseline_cents)
    def forecast_total_cents = rows.sum(&:forecast_cents)
    def delta_total_cents = forecast_total_cents - baseline_total_cents
    def delayed_rows = rows.select(&:delayed?)
    def delay_days = rows.sum { |row| row.delay_days.to_f }

    private

    def rollup(side)
      months.index_with { |month| rows.sum { |row| row.public_send(side).fetch(month, 0) } }
    end
  end

  def initialize(project)
    @project = project
    @calendar = ProjectCalendar.new(project)
    @delays = project.delays.to_a
  end

  def call
    rows = @project.trades.includes(:trade_costs, :trade_discipline).ordered.map { |trade| build_row(trade) }
    months = rows.flat_map { |row| row.baseline.keys + row.forecast.keys }.uniq.sort
    Result.new(rows: rows, months: months)
  end

  private

  def build_row(trade)
    baseline = baseline_series(trade)
    delay_days = @delays.sum { |delay| delay.days_for(trade).to_f }
    method = delay_method
    forecast = delay_days.positive? ? apply(trade, baseline, delay_days, method) : baseline

    Row.new(trade: trade, baseline: baseline, forecast: forecast,
            delay_days: delay_days, method: delay_days.positive? ? method : nil,
            new_start: delay_days.positive? ? shifted(trade.starts_on, delay_days) : trade.starts_on,
            new_finish: delay_days.positive? ? shifted(trade.finishes_on, delay_days) : trade.finishes_on)
  end

  # The project-total basis lands in the month of its date; monthly entries land in
  # their own month.
  def baseline_series(trade)
    trade.trade_costs.each_with_object(Hash.new(0)) do |cost, series|
      date = cost.basis == "monthly" ? cost.project_period.starts_on : cost.occurs_on
      series[date.beginning_of_month] += cost.amount_cents.to_i
    end
  end

  # A stretch unless every recorded delay asks for a shift.
  def delay_method
    return "shift" if @delays.present? && @delays.all? { |delay| delay.method == "shift" }

    "stretch"
  end

  def apply(trade, baseline, delay_days, method)
    return baseline if baseline.empty?

    method == "shift" ? shift_series(baseline, offset_for(trade, delay_days)) : stretch(trade, baseline, delay_days)
  end

  def shifted(date, delta_days)
    return nil if date.blank?

    @calendar.add_working_days(date, delta_days.to_f.to_i)
  end

  def offset_for(trade, delta_days)
    return 0 if trade.starts_on.blank? || delta_days.to_f.zero?

    @calendar.month_offset(trade.starts_on, shifted(trade.starts_on, delta_days))
  end

  # Always a new hash: the baseline is never mutated, even when the change stays
  # inside one month and the offset is zero.
  def shift_series(series, offset)
    series.each_with_object(Hash.new(0)) { |(month, cents), moved| moved[month >> offset] += cents }
  end

  # Same total over a longer (or shorter) duration, keeping the imported shape: only
  # the added days' worth of money moves to the end. Spreading the whole total over the
  # new month count would smear a lump (a $1.98m preliminaries month) across the job,
  # which is not what a five-day extension does.
  def stretch(trade, series, delta)
    moved = shift_series(series, offset_for(trade, delta))
    total = series.values.sum
    days = trade.working_days
    return moved if delta.zero? || days.zero? || total.zero?

    share = (total * delta.abs / days).round
    return moved if share.zero?

    tail = @calendar.month_of(shifted(trade.finishes_on, delta))
    keys = moved.keys.sort

    if delta.positive?
      # Pull the added days' worth out of the curve and land it at the new finish.
      pulled = MoneySplitter.allocate(share, moved.values_at(*keys))
      keys.each_with_index { |month, index| moved[month] -= pulled[index] }
      moved[tail] = (moved[tail] || 0) + share
    else
      # Accelerated: the same money in less time, so the tail's share returns to the curve.
      from_tail = [ moved[tail].to_i, share ].min
      return moved if from_tail.zero?

      moved[tail] -= from_tail
      pushed = MoneySplitter.allocate(from_tail, moved.values_at(*keys).map(&:abs))
      keys.each_with_index { |month, index| moved[month] += pushed[index] }
    end

    moved
  end
end

# frozen_string_literal: true

# The project's cash by month: the baseline as imported, the forecast once the
# project's recorded delays are applied, and — when payment certificates have been
# imported — the certified actuals and the remaining contract value re-forecast from
# the latest certificate. Nothing is stored: a delay is a fact on the project, a
# certificate is a fact too, and the forecast is calculated from them.
#
# A delay never adds cost: "stretch" (shown as Extend PC Date) spreads the same money
# over a longer duration, or "shift" (shown as Hold PC Date) moves the money later.
# Stretch keeps the imported shape and moves only the added days' worth of money to the
# end, so a lump like a preliminaries month stays where the client put it.
#
# A payment certificate is cash: what the assessor has certified is actual, and the
# contract value still to come is spread over the months after it on the (delay-
# adjusted) forecast shape. The forecast then ties to the certificate's contract total
# instead of the workbook's plan.
#
# Approved additions and variations add their cost evenly across the months in their
# window (negative amounts deduct). They sit on the forecast only — the baseline stays
# the plan as imported — and on top of a confirmed certificate's forecast.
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

  Result = Struct.new(:rows, :months, :forecast_override, :actual_by_month, :variation_by_month,
                      keyword_init: true) do
    def baseline_by_month = @baseline_by_month ||= rollup(:baseline)
    def forecast_by_month
      @forecast_by_month ||= begin
        base = forecast_override ? overridden_forecast : rollup(:forecast)
        months.index_with { |month| base[month].to_i + variation_series[month].to_i }
      end
    end
    def delta_by_month = months.to_h { |m| [ m, forecast_by_month[m] - baseline_by_month[m] ] }
    def baseline_total_cents = rows.sum(&:baseline_cents)
    def forecast_total_cents = forecast_by_month.values.sum
    def delta_total_cents = forecast_total_cents - baseline_total_cents
    def delayed_rows = rows.select(&:delayed?)
    def delay_days = rows.sum { |row| row.delay_days.to_f }

    # Certified cash by month from the payment certificates (empty without any).
    def certified_actual_by_month = actual_by_month || {}
    def certificates? = certified_actual_by_month.present?
    def certified_total_cents = certified_actual_by_month.values.sum
    def remaining_after_certificates_cents = forecast_total_cents - certified_total_cents

    # Approved additions and variations by month (empty when none).
    def variation_series = variation_by_month || {}
    def variations? = variation_series.present?
    def variation_total_cents = variation_series.values.sum

    private

    def overridden_forecast
      months.index_with { |month| forecast_override[month].to_i }
    end

    def rollup(side)
      months.index_with { |month| rows.sum { |row| row.public_send(side).fetch(month, 0) } }
    end
  end

  def initialize(project)
    @project = project
    @calendar = ProjectCalendar.new(project)
    @delays = project.delays.to_a
    @certificates = project.payment_certificates.confirmed.latest_first.to_a
    @variations = project.project_variations.ordered.to_a
  end

  def call
    rows = @project.trades.includes(:trade_costs, :trade_discipline).ordered.map { |trade| build_row(trade) }
    additions = variation_by_month
    months = (rows.flat_map { |row| row.baseline.keys + row.forecast.keys } + additions.keys).uniq.sort

    if @certificates.empty?
      return Result.new(rows: rows, months: months, variation_by_month: additions)
    end

    base_forecast = months.index_with { |month| rows.sum { |row| row.forecast.fetch(month, 0) } }
    actual, forecast = certificate_adjustment(base_forecast)
    Result.new(rows: rows, months: (months + forecast.keys + actual.keys).uniq.sort,
               forecast_override: forecast, actual_by_month: actual, variation_by_month: additions)
  end

  private

  # Each approved addition or variation spread evenly across the months its window
  # covers. Negative amounts (credits/omissions) keep their sign.
  def variation_by_month
    @variation_by_month ||= @variations.each_with_object(Hash.new(0)) do |variation, series|
      months = @calendar.months_between(variation.starts_on, variation.finishes_on)
      next if months.empty?

      parts = MoneySplitter.allocate(variation.amount_cents.to_i, Array.new(months.size, 1.0))
      months.each_with_index { |month, index| series[month] += parts[index] }
    end.reject { |_month, cents| cents.zero? }
  end

  def build_row(trade)
    baseline = baseline_series(trade)
    affecting = @delays.select { |delay| delay.days_for(trade).positive? }
    delay_days = affecting.sum { |delay| delay.days_for(trade).to_f }
    method = delay_method(affecting)
    forecast = delay_days.positive? ? apply(trade, baseline, delay_days, method) : baseline

    Row.new(trade: trade, baseline: baseline, forecast: forecast,
            delay_days: delay_days, method: delay_days.positive? ? method : nil,
            new_start: delay_days.positive? ? shifted(trade.starts_on, delay_days) : trade.starts_on,
            new_finish: delay_days.positive? ? shifted(trade.finishes_on, delay_days) : trade.finishes_on)
  end

  # Certified cash is actual, and the contract value not yet certified is forecast after
  # it. Every imported certificate contributes its assessed-this-claim amount to the
  # month it is payable; whatever the imported certificates don't itemise was certified
  # before them and sits in the month before the earliest claim. Months up to the
  # latest payment date keep only those actuals; the remainder is spread over the
  # months after it on the delay-adjusted forecast shape.
  def certificate_adjustment(base_forecast)
    latest = @certificates.first
    actual = Hash.new(0)

    @certificates.each do |certificate|
      payable_month = (certificate.payment_due_on || certificate.date_issued).beginning_of_month
      actual[payable_month] += certificate.assessed_cents.to_i
    end

    opening = latest.assessed_to_date_cents.to_i - actual.values.sum
    if opening.positive?
      earliest = @certificates.min_by { |certificate| [ certificate.reference_date, certificate.id ] }
      actual[earliest.reference_date.beginning_of_month - 1.month] += opening
    end
    actual = actual.reject { |_month, cents| cents.zero? }

    cutoff = actual.keys.max
    remainder = [ latest.contract_total_cents.to_i - latest.assessed_to_date_cents.to_i, 0 ].max
    future = spread_remainder(base_forecast, cutoff, remainder)
    forecast = (actual.merge(future) { |_month, a, b| a + b }).reject { |_month, cents| cents.zero? }
    [ actual, forecast ]
  end

  def spread_remainder(base_forecast, cutoff, remainder)
    return {} if remainder.zero?

    future_months = base_forecast.keys.select { |month| month > cutoff }.sort
    weights = future_months.map { |month| [ base_forecast[month].to_i, 0 ].max }
    if weights.sum.positive?
      return future_months.zip(MoneySplitter.allocate(remainder, weights)).to_h
    end

    # Nothing forecast after the certificate: spread evenly over the remaining months
    # the forecast covers, or just the next month when it has none.
    start = cutoff.next_month
    finish = base_forecast.keys.max
    months = finish && finish > start ? (start..finish).to_a : [ start ]
    months.zip(MoneySplitter.allocate(remainder, Array.new(months.size, 1.0))).to_h
  end

  # The project-total basis lands in the month of its date; monthly entries land in
  # their own month.
  def baseline_series(trade)
    trade.trade_costs.each_with_object(Hash.new(0)) do |cost, series|
      date = cost.basis == "monthly" ? cost.project_period.starts_on : cost.occurs_on
      series[date.beginning_of_month] += cost.amount_cents.to_i
    end
  end

  # A stretch unless every delay that hits this trade asks for a shift — a
  # trade-scoped shift delay must not change how the rest of the project moves.
  def delay_method(affecting)
    return "shift" if affecting.present? && affecting.all? { |delay| delay.method == "shift" }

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

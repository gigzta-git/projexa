# frozen_string_literal: true

# Shared loading for the Summary trade × month grid — used by the Summary page and
# by the inline monthly cell edit's turbo-stream re-render.
module ProjectSummaryGrid
  extend ActiveSupport::Concern

  private

  # Builds everything the Summary grid (and its turbo-stream cell refresh) needs.
  def load_summary(side)
    @side = side
    @result = CashFlowForecast.new(@project).call
    @disciplines = @project.trade_disciplines.ordered.to_a
    @trades = Trade.where(trade_discipline_id: @disciplines.map(&:id)).includes(:trade_costs, :trade_activities)
                   .order(:position, :name).to_a
    @trades_by_discipline = @trades.group_by(&:trade_discipline_id)
    @rows_by_trade = @result.rows.index_by { |row| row.trade.id }
    # Both sides show the same months and the same rows (only the numbers change):
    # the result's months already include every trade baseline/forecast month plus
    # variation and certificate months.
    @months = @result.months
    @variations = @project.project_variations.ordered.includes(:variation_activities).to_a
    calendar = @project.calendar
    @variation_rows = @variations.map do |variation|
      series = variation.month_series(calendar)
      activity_rows = variation.has_activities? ? variation_activity_rows(variation, calendar) : []
      { variation: variation, series: series, total_cents: series.values.sum, activity_rows: activity_rows }
    end
    @certificate_adjustment = @side == :forecast ? certificate_adjustment_series : {}
    # Certificates are project facts: the summary panel and the difference flags
    # render on both sides so switching Forecast/Baseline only changes the numbers.
    @confirmed_certificates = @project.payment_certificates.confirmed.latest_first.to_a
    @confirmed_progress_claims = @project.progress_claims.confirmed.latest_first
                                        .includes(:lines, :certified_by_certificate).to_a
    @uncertified_progress_claims = @confirmed_progress_claims.reject do |claim|
      claim.certified? || @confirmed_certificates.any? { |certificate| claim.covered_by_certificate?(certificate) }
    end
    @certificate_differences = @confirmed_certificates
                               .reject { |cert| cert.difference_cents.zero? }
                               .group_by { |cert| cert.payment_due_on.beginning_of_month }
    @side_total_cents = @side == :baseline ? @result.baseline_total_cents : @result.forecast_total_cents
    @summary_admin = Current.user&.staff? || false
    @summary_current_month = Date.current.beginning_of_month
    @certified_months = @result.certified_actual_by_month.keys.to_set
    @percentage_month_set = @result.months.select do |month|
      month >= @summary_current_month && !@certified_months.include?(month)
    end.to_set
    @percent_basis_cents = @result.remaining_uncertified_total_cents(side: @side, current_month: @summary_current_month)
    @claimed_months_by_trade = @side == :forecast ? (@result.progress_claim_months_by_trade || {}) : {}
    @over_budget_rows = over_budget_rows
  end

  # Trades whose Baseline month cells add up to more than the trade's total (its budget
  # as imported or entered): the Summary highlights them and warns. Read from the
  # Baseline on both sides so the warning banner doesn't make the layout jump between
  # Forecast and Baseline.
  def over_budget_rows
    @trades.filter_map do |trade|
      row = @rows_by_trade[trade.id]
      next unless row && trade.budget_cents.present?

      total = row.baseline_cents
      next unless total > trade.budget_cents

      { trade: trade, total_cents: total, budget_cents: trade.budget_cents,
        over_cents: total - trade.budget_cents }
    end
  end

  # Each activity of a variation as its own signed month series, indented under the
  # variation's row on the Summary grid.
  def variation_activity_rows(variation, calendar)
    sign = variation.amount_cents.to_i.negative? ? -1 : 1
    variation.variation_activities.sort_by { |activity| [ activity.starts_on, activity.id ] }.map do |activity|
      series = activity.monthly_amounts(calendar).transform_values { |cents| sign * cents }
      { activity: activity, series: series, total_cents: series.values.sum }
    end
  end

  # Confirmed certificates replace the trade shapes for the forecast with actuals
  # plus the re-spread remainder. This is the per-month difference so the summary
  # grid's rows still walk down to the forecast Total.
  def certificate_adjustment_series
    @result.months.each_with_object({}) do |month, series|
      trades_total = @result.rows.sum { |row| row.forecast.fetch(month, 0).to_i }
      variations_total = @result.variation_by_month.to_h.fetch(month, 0).to_i
      series[month] = @result.forecast_by_month[month].to_i - trades_total - variations_total
    end.reject { |_month, cents| cents.zero? }
  end
end

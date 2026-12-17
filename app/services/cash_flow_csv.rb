# frozen_string_literal: true

require "csv"

# The month-by-month forecast as a CSV document (baseline, forecast, change and
# running forecast total).
module CashFlowCsv
  module_function

  def generate(result)
    CSV.generate do |csv|
      csv << [ "Month", "Baseline", "Forecast", "Change", "Cumulative forecast" ]
      running = 0
      result.months.each do |month|
        base = result.baseline_by_month[month]
        forecast = result.forecast_by_month[month]
        running += forecast
        csv << [ month.strftime("%Y-%m"), base, forecast, forecast - base, running ]
      end
      csv << [ "Total", result.baseline_total_cents, result.forecast_total_cents,
               result.delta_total_cents, running ]
    end
  end
end

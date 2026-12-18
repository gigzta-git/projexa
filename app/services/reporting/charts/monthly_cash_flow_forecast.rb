# frozen_string_literal: true

module Reporting
  module Charts
    # Forecast cash by month across the project — the Total Contract Works monthly
    # shape the workbook's graph shows, with delays, variations and certificates
    # applied by CashFlowForecast.
    class MonthlyCashFlowForecast < Reporting::Chart
      configure key: "monthly_cash_flow_forecast",
                title: "Monthly Cash Flow Forecast",
                description: "Forecast cash by month — the project's monthly cash flow forecast, with recorded delays, variations and confirmed certificates applied.",
                outputs: %i[ pdf png ]

      def all_points
        @all_points ||= begin
          result = CashFlowForecast.new(project).call
          result.months.sort.map do |month|
            Point.new(label: month.strftime("%b %y"),
                      month: month,
                      cents: result.forecast_by_month[month].to_i)
          end
        end
      end
    end
  end
end

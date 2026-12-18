# frozen_string_literal: true

module Reporting
  # The project's available report graphs, in page order. Adding a graph means
  # writing a Reporting::Chart subclass and listing it here.
  module ChartRegistry
    CHARTS = [
      Reporting::Charts::MonthlyCashFlowForecast
    ].freeze

    module_function

    def all(project, cash_flow: nil, timeframe: nil)
      CHARTS.map { |chart_class| chart_class.new(project, cash_flow: cash_flow, timeframe: timeframe) }
    end

    def find(key, project, cash_flow: nil, timeframe: nil)
      chart_class = CHARTS.find { |candidate| candidate.key.to_s == key.to_s }
      chart_class&.new(project, cash_flow: cash_flow, timeframe: timeframe)
    end

    def for_keys(keys, project, cash_flow: nil, timeframe: nil)
      Array(keys).map(&:to_s).uniq.filter_map do |key|
        find(key, project, cash_flow: cash_flow, timeframe: timeframe)
      end
    end
  end
end

# frozen_string_literal: true

module Reporting
  # The project's available report graphs, in page order. Adding a graph means
  # writing a Reporting::Chart subclass and listing it here.
  module ChartRegistry
    CHARTS = [
      Reporting::Charts::MonthlyCashFlowForecast,
      Reporting::Charts::ScheduleGantt
    ].freeze

    module_function

    def all(project, cash_flow: nil, timeframe: nil, result: nil)
      CHARTS.map do |chart_class|
        chart_class.new(project, cash_flow: cash_flow, timeframe: timeframe, result: result)
      end
    end

    def find(key, project, cash_flow: nil, timeframe: nil, result: nil)
      chart_class = CHARTS.find { |candidate| candidate.key.to_s == key.to_s }
      chart_class&.new(project, cash_flow: cash_flow, timeframe: timeframe, result: result)
    end

    def for_keys(keys, project, cash_flow: nil, timeframe: nil, result: nil)
      Array(keys).map(&:to_s).uniq.filter_map do |key|
        find(key, project, cash_flow: cash_flow, timeframe: timeframe, result: result)
      end
    end

    # The timeframe and requested charts from URL params (charts[] plus range or
    # from/to), shared by the reports that append graphs to a PDF.
    def for_params(project, params, cash_flow: nil, result: nil)
      timeframe = Reporting::Timeframe.from_params(params)
      charts = for_keys(Array(params[:charts]), project, cash_flow: cash_flow,
                        timeframe: timeframe, result: result)
      [ timeframe, charts ]
    end
  end
end

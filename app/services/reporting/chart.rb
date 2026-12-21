# frozen_string_literal: true

module Reporting
  # One reportable graph: its metadata, its data points and the outputs it offers.
  # Subclasses declare their manifest with `configure` and implement `points`.
  class Chart
    Point = Struct.new(:label, :month, :cents, keyword_init: true)

    class << self
      def configure(key:, title:, description:, outputs:)
        @key = key
        @title = title
        @description = description
        @outputs = outputs
      end

      attr_reader :key, :title, :description, :outputs
    end

    attr_reader :project, :cash_flow, :timeframe, :result

    def initialize(project, cash_flow: nil, timeframe: nil, result: nil)
      @project = project
      @cash_flow = cash_flow
      @timeframe = timeframe || Reporting::Timeframe.new
      @result = result
    end

    # The shared forecast result for this page/download when one was supplied, or
    # one computed on demand for a chart used on its own.
    def forecast_result
      @forecast_result ||= result || CashFlowForecast.new(project).call
    end

    def key = self.class.key
    def title = self.class.title
    def description = self.class.description
    def output_formats = self.class.outputs

    def output_definitions
      Reporting::OutputRegistry.for(self)
    end

    def points
      @points ||= all_points.select { |point| timeframe.include?(point.month) }
    end

    def all_points
      raise NotImplementedError
    end

    def empty?
      points.empty?
    end

    def gantt? = false

    # Chartkick takes amounts in the currency's major unit, with category labels.
    def chartkick_data
      points.map { |point| [ point.label, point.cents / 100.0 ] }
    end

    def filename(extension)
      "#{project.name.parameterize}-#{key.to_s.dasherize}.#{extension}"
    end

    def pdf_report(document: nil, new_page: false, footer: true)
      Reporting::PdfChartReport.new(self, document: document, new_page: new_page, footer: footer)
    end
  end
end

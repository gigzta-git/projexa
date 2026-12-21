# frozen_string_literal: true

module Reporting
  module Charts
    # Project schedule by trade: each row shows the baseline dates and the
    # delay-adjusted forecast dates across the selected Reporting timeframe.
    class ScheduleGantt < Reporting::Chart
      configure key: "schedule_gantt",
                title: "Schedule / Gantt",
                description: "Project schedule by trade — baseline dates against delay-adjusted forecast dates.",
                outputs: %i[ pdf ]

      Row = Struct.new(:trade, :discipline, :baseline_start, :baseline_finish,
                       :forecast_start, :forecast_finish, :delay_days, keyword_init: true) do
        def delayed?
          forecast_start != baseline_start || forecast_finish != baseline_finish
        end
      end

      def gantt? = true

      def all_rows
        @all_rows ||= forecast_result.rows.filter_map do |forecast_row|
          trade = forecast_row.trade
          next unless trade.starts_on && trade.finishes_on

          Row.new(
            trade: trade,
            discipline: trade.trade_discipline,
            baseline_start: trade.starts_on,
            baseline_finish: trade.finishes_on,
            forecast_start: forecast_row.new_start || trade.starts_on,
            forecast_finish: forecast_row.new_finish || trade.finishes_on,
            delay_days: forecast_row.delay_days.to_f
          )
        end
      end

      def rows
        @rows ||= begin
          window_start, window_end = window
          if window_start.nil?
            []
          else
            all_rows.select do |row|
              overlaps?(row.baseline_start, row.baseline_finish, window_start, window_end) ||
                overlaps?(row.forecast_start, row.forecast_finish, window_start, window_end)
            end
          end
        end
      end

      def empty? = rows.empty?

      def window
        return @window if defined?(@window)

        @window = nil
        return nil if all_rows.empty?

        project_start = all_rows.map { |row| [ row.baseline_start, row.forecast_start ].compact.min }.min
        project_end = all_rows.map { |row| [ row.baseline_finish, row.forecast_finish ].compact.max }.max
        window_start = (timeframe.from_month || project_start).beginning_of_month
        window_end = (timeframe.to_month || project_end).end_of_month
        @window = [ window_start, window_end ]
      end

      def months
        @months ||= begin
          window_start, window_end = window
          if window_start.nil?
            []
          else
            result = []
            month = window_start
            while month <= window_end
              result << month
              month = month.next_month
            end
            result
          end
        end
      end

      def current_month
        @current_month ||= Date.current.beginning_of_month
      end

      def current_month?(month)
        month.to_date.beginning_of_month == current_month
      end

      def past_month?(month)
        month.to_date.beginning_of_month < current_month
      end

      def current_month_in_window?
        months.any? { |month| current_month?(month) }
      end

      def past_months?
        months.any? { |month| past_month?(month) }
      end

      def month_spans
        @month_spans ||= begin
          window_start, window_end = window
          total = total_days
          if total.zero?
            []
          else
            months.map do |month|
              start_date = [ month, window_start ].max
              end_date = [ month.end_of_month, window_end ].min
              days = (end_date - start_date + 1).to_i
              { month: month, days: days, percent: days.to_f / total * 100 }
            end
          end
        end
      end

      def total_days
        window_start, window_end = window
        window_start && window_end ? (window_end - window_start + 1).to_i : 0
      end

      def bar_for(start_date, finish_date)
        window_start, window_end = window
        return nil unless window_start && window_end && start_date && finish_date

        start_date = [ start_date.to_date, window_start ].max
        finish_date = [ finish_date.to_date, window_end ].min
        return nil if finish_date < start_date

        {
          left: (start_date - window_start).to_f / total_days * 100,
          width: (finish_date - start_date + 1).to_f / total_days * 100,
          start_date: start_date,
          finish_date: finish_date
        }
      end

      def grouped_rows
        rows.group_by(&:discipline).sort_by { |discipline, _| [ discipline.position.to_i, discipline.name ] }
      end

      def pdf_report(document: nil, new_page: false, footer: true)
        Reporting::PdfGanttReport.new(self, document: document, new_page: new_page, footer: footer)
      end

      private

      def overlaps?(start_date, finish_date, window_start, window_end)
        start_date && finish_date && start_date <= window_end && finish_date >= window_start
      end
    end
  end
end

# frozen_string_literal: true

module Reporting
  # The month range shown by the Reporting graphs and their downloads. Presets
  # cover the whole project, the current financial year (July-June) and the next
  # 12 calendar months; a custom range accepts a From and/or To month.
  class Timeframe
    PRESETS = {
      "all" => "All months",
      "fy" => "Current financial year",
      "next_12" => "Next 12 months"
    }.freeze

    attr_reader :preset, :from_month, :to_month

    def self.from_params(params, today: Date.current)
      range = params[:range].to_s
      return new(preset: "fy", today: today) if range == "fy"
      return new(preset: "next_12", today: today) if range == "next_12"

      from_month = parse_month(params[:from])
      to_month = parse_month(params[:to])
      if from_month || to_month
        from_month, to_month = to_month, from_month if from_month && to_month && from_month > to_month
        new(preset: "custom", from_month: from_month, to_month: to_month)
      else
        new(preset: "all")
      end
    end

    def self.parse_month(value)
      raw = value.to_s.strip
      return nil unless /\A\d{4}-\d{2}\z/.match?(raw)

      Date.strptime("#{raw}-01", "%Y-%m-%d").beginning_of_month
    rescue ArgumentError
      nil
    end

    def initialize(preset: "all", from_month: nil, to_month: nil, today: Date.current)
      @preset = preset
      case preset
      when "fy"
        financial_year_end = today.month >= 7 ? today.year + 1 : today.year
        @from_month = Date.new(financial_year_end - 1, 7, 1)
        @to_month = Date.new(financial_year_end, 6, 1)
      when "next_12"
        @from_month = today.beginning_of_month
        @to_month = @from_month >> 11
      else
        @from_month = from_month&.to_date&.beginning_of_month
        @to_month = to_month&.to_date&.beginning_of_month
      end
    end

    def include?(month)
      month = month.to_date.beginning_of_month
      (from_month.nil? || month >= from_month) && (to_month.nil? || month <= to_month)
    end

    def query_params
      case preset
      when "fy", "next_12"
        { range: preset }
      when "custom"
        { from: from_month&.strftime("%Y-%m"), to: to_month&.strftime("%Y-%m") }.compact
      else
        {}
      end
    end

    def display_label
      case preset
      when "all"
        "All months"
      when "fy"
        "Current financial year (#{range_text})"
      when "next_12"
        "Next 12 months (#{range_text})"
      else
        text = range_text
        text.present? ? "Custom range (#{text})" : "Custom range"
      end
    end

    private

    def range_text
      if from_month && to_month
        "#{from_month.strftime('%b %y')} - #{to_month.strftime('%b %y')}"
      elsif from_month
        "from #{from_month.strftime('%b %y')}"
      elsif to_month
        "to #{to_month.strftime('%b %y')}"
      else
        ""
      end
    end
  end
end

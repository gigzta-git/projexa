# frozen_string_literal: true

# A graph as a downloadable A4 landscape PDF, drawn as vector graphics with Prawn
# (no browser or native image library on the server).
module Reporting
  class PdfChartReport
    include Prawn::View

    NAVY = "14263D"
    TEAL = "168C83"
    MUTED = "4A5568"
    HAIRLINE = "C3CBD9"
    GRID = "E4E9F2"

    def initialize(chart, document: nil, new_page: false, footer: true)
      @chart = chart
      @project = chart.project
      @footer = footer
      @document = document || Prawn::Document.new(page_size: "A4", page_layout: :landscape, margin: [ 36, 36, 36, 36 ])
      @document.start_new_page(layout: :landscape) if new_page
      build
    end

    def document = @document
    def render = document.render

    private

    def build
      header
      if @chart.empty?
        empty_state
      else
        draw_chart
      end
      footer if @footer
    end

    def header
      font_size(18) { text @chart.title, style: :bold, color: NAVY }
      move_down 2
      font_size(9) { text @chart.description.to_s.gsub(/[\u2014\u2013]/, "-"), color: MUTED }
      move_down 4
      cash_flow_label = @chart.cash_flow ? "#{@chart.cash_flow.name} (#{@chart.cash_flow.stance_label})" : "No cash flow"
      font_size(8) do
        text "Project: #{@project.name}    |    Cash flow: #{cash_flow_label}    |    " \
             "Currency: #{@project.money_currency}    |    Prepared #{Time.current.strftime('%d %b %Y %H:%M')}",
             color: NAVY
      end
      move_down 2
      font_size(8) { text "Timeframe: #{@chart.timeframe.display_label}", color: NAVY }
      move_down 6
      stroke_color HAIRLINE
      line_width 0.5
      stroke_horizontal_rule
      move_down 8
    end

    def empty_state
      bounding_box([ 0, cursor - 40 ], width: bounds.width, height: 120) do
        text "No cash flow data yet.", size: 11, color: MUTED, align: :center
      end
    end

    def draw_chart
      points = @chart.points
      left = 78
      right = bounds.width
      top = cursor
      bottom = 58
      width = right - left
      height = top - bottom

      axis_min, axis_max, step = axis_scale(points.map(&:cents))
      ticks = ((axis_max - axis_min) / step).round

      (0..ticks).each do |index|
        value = (axis_min + step * index).round
        y = y_for(value, axis_min, axis_max, bottom, height)
        stroke_color GRID
        line_width 0.5
        stroke_line [ left, y ], [ right, y ]
        fill_color MUTED
        text_box axis_money(value), at: [ 0, y - 2.5 ], width: left - 8, height: 10,
                 size: 7, align: :right, overflow: :shrink_to_fit
      end

      stroke_color HAIRLINE
      line_width 0.8
      stroke_line [ left, bottom ], [ left, top ]
      stroke_line [ left, bottom ], [ right, bottom ]

      draw_labels(points, left, bottom, width)
      draw_line(points, axis_min, axis_max, left, bottom, width, height)
    end

    def draw_labels(points, left, bottom, width)
      count = points.size
      step_x = count > 1 ? width.to_f / (count - 1) : 0
      every = [ (count / 12.0).ceil, 1 ].max

      fill_color MUTED
      points.each_with_index do |point, index|
        next unless (index % every).zero?

        x = x_for(index, count, left, width)
        text_box point.label, at: [ x - 22, bottom - 13 ], width: 44, height: 10,
                 size: 6.5, align: :center, overflow: :shrink_to_fit
      end
    end

    def draw_line(points, axis_min, axis_max, left, bottom, width, height)
      count = points.size
      stroke_color TEAL
      line_width 1.8
      points.each_with_index do |point, index|
        x = x_for(index, count, left, width)
        y = y_for(point.cents, axis_min, axis_max, bottom, height)
        index.zero? ? move_to([ x, y ]) : line_to([ x, y ])
      end
      stroke
    end

    def x_for(index, count, left, width)
      return left + (width / 2.0) if count <= 1

      left + (width.to_f * index / (count - 1))
    end

    def y_for(value, axis_min, axis_max, bottom, height)
      bottom + ((value - axis_min).to_f / (axis_max - axis_min) * height)
    end

    def axis_scale(values)
      min_value = [ values.min.to_i, 0 ].min
      max_value = [ values.max.to_i, 0 ].max
      return [ 0, 1, 1 ] if max_value == min_value

      step = nice_step((max_value - min_value).to_f / 4.0)
      axis_min = (min_value / step.to_f).floor * step
      axis_max = (max_value / step.to_f).ceil * step
      axis_max = axis_min + step if axis_max <= axis_min
      [ axis_min.to_i, axis_max.to_i, step.to_i ]
    end

    def nice_step(raw)
      return 1 if raw <= 0

      magnitude = 10**Math.log10(raw).floor
      residual = raw / magnitude
      nice =
        if residual <= 1
          1
        elsif residual <= 2
          2
        elsif residual <= 5
          5
        else
          10
        end
      nice * magnitude
    end

    def axis_money(cents)
      Money.new(cents.to_i, @project.money_currency).format.sub(/\.00\z/, "")
    end

    def footer
      number_pages "#{@project.name} - #{@chart.title} - page <page> of <total> - " \
                   "prepared #{Time.current.strftime('%d %b %Y %H:%M')}",
                   at: [ 0, -18 ], size: 6.5, color: MUTED, width: bounds.width, align: :center
    end
  end
end

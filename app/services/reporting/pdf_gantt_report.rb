# frozen_string_literal: true

# The Schedule / Gantt chart as an A4 landscape PDF, drawn as vector bars with
# Prawn (no browser or image library needed on the server).
module Reporting
  class PdfGanttReport
    include Prawn::View

    NAVY = "14263D"
    TEAL = "168C83"
    MUTED = "4A5568"
    HAIRLINE = "C3CBD9"
    GRID = "E4E9F2"
    BASELINE = "C3CBD9"
    GROUP_BG = "F1F4F8"
    PAST_BG = "F2F4F8"
    CURRENT_BG = "E3F2EE"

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
        draw_gantt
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
      move_down 1
      font_size(7) { text "Bars: baseline (grey) and delay-adjusted forecast (teal). Past months are shaded; the current month is highlighted.", color: MUTED }
      move_down 6
      stroke_color HAIRLINE
      line_width 0.5
      stroke_horizontal_rule
      move_down 8
    end

    def empty_state
      message = @chart.all_rows.any? ? "No scheduled trades in this timeframe." : "No scheduled trades yet."
      bounding_box([ 0, cursor - 40 ], width: bounds.width, height: 120) do
        text message, size: 11, color: MUTED, align: :center
      end
    end

    def draw_gantt
      @label_width = 150
      @timeline_left = 160
      @timeline_width = bounds.width - @timeline_left
      @row_height = 22
      @group_height = 14

      start_timeline_page
      @chart.grouped_rows.each do |discipline, rows|
        ensure_space(@group_height + @row_height)
        draw_group(discipline)
        rows.each do |row|
          ensure_space(@row_height + 2)
          draw_row(row)
        end
      end
    end

    def start_timeline_page
      @timeline_top = cursor
      draw_month_header
    end

    def ensure_space(height)
      return if cursor >= height + 12

      start_new_page(layout: :landscape)
      header
      start_timeline_page
    end

    def draw_month_header
      top = cursor
      fill_color MUTED
      text_box "Trade", at: [ 0, top - 8 ], width: @label_width, height: 10, size: 7, style: :bold
      x = @timeline_left
      @chart.month_spans.each do |span|
        width = @timeline_width * span[:percent] / 100.0
        if @chart.current_month?(span[:month])
          fill_color CURRENT_BG
          fill_rectangle [ x, top ], width, 12
        elsif @chart.past_month?(span[:month])
          fill_color PAST_BG
          fill_rectangle [ x, top ], width, 12
        end
        stroke_color GRID
        line_width 0.3
        stroke_line [ x, top ], [ x, top - 11 ]
        fill_color(@chart.current_month?(span[:month]) ? TEAL : MUTED)
        text_box span[:month].strftime("%b %y"), at: [ x, top - 8 ], width: width, height: 10,
                 size: 6, align: :center, overflow: :shrink_to_fit
        x += width
      end
      stroke_color HAIRLINE
      line_width 0.6
      stroke_line [ 0, top - 12 ], [ bounds.width, top - 12 ]
      move_down 16
    end

    def draw_group(discipline)
      top = cursor
      fill_color GROUP_BG
      fill_rectangle [ 0, top ], bounds.width, @group_height
      fill_color NAVY
      text_box discipline.name.to_s.upcase, at: [ 4, top - 10 ], width: bounds.width - 8, height: 10,
               size: 6.5, style: :bold, overflow: :shrink_to_fit
      stroke_color HAIRLINE
      line_width 0.4
      stroke_line [ 0, top - @group_height ], [ bounds.width, top - @group_height ]
      move_down @group_height
    end

    def draw_row(row)
      top = cursor
      fill_color NAVY
      text_box row.trade.name, at: [ 0, top - 2 ], width: @label_width, height: 10,
               size: 7, overflow: :shrink_to_fit
      fill_color MUTED
      text_box "#{format_date(row.baseline_start)} - #{format_date(row.baseline_finish)}",
               at: [ 0, top - 11 ], width: @label_width, height: 8, size: 5.5, overflow: :shrink_to_fit

      draw_month_shading(top, @row_height - 2)
      draw_month_grid(top, @row_height - 2)
      if row.delayed?
        draw_bar(row.baseline_start, row.baseline_finish, top - 3, BASELINE)
        draw_bar(row.forecast_start, row.forecast_finish, top - 11, TEAL)
      else
        draw_bar(row.forecast_start, row.forecast_finish, top - 7, TEAL)
      end

      stroke_color GRID
      line_width 0.4
      stroke_line [ 0, top - @row_height + 2 ], [ bounds.width, top - @row_height + 2 ]
      move_down @row_height
    end

    def draw_month_shading(top, height)
      x = @timeline_left
      @chart.month_spans.each do |span|
        width = @timeline_width * span[:percent] / 100.0
        if @chart.current_month?(span[:month])
          fill_color CURRENT_BG
          fill_rectangle [ x, top ], width, height
        elsif @chart.past_month?(span[:month])
          fill_color PAST_BG
          fill_rectangle [ x, top ], width, height
        end
        x += width
      end
    end

    def draw_month_grid(top, height)
      x = @timeline_left
      stroke_color GRID
      line_width 0.3
      @chart.month_spans.each do |span|
        stroke_line [ x, top ], [ x, top - height ]
        x += @timeline_width * span[:percent] / 100.0
      end
    end

    def draw_bar(start_date, finish_date, y, color)
      bar = @chart.bar_for(start_date, finish_date)
      return unless bar

      x = @timeline_left + @timeline_width * bar[:left] / 100.0
      width = [ @timeline_width * bar[:width] / 100.0, 1.5 ].max
      x = [ x, @timeline_left + @timeline_width - 1 ].min
      fill_color color
      fill_rounded_rectangle [ x, y ], width, 4, 1.2
    end

    def format_date(date)
      date&.strftime("%d %b %y")
    end

    def footer
      number_pages "#{@project.name} - #{@chart.title} - page <page> of <total> - " \
                   "prepared #{Time.current.strftime('%d %b %Y %H:%M')}",
                   at: [ 0, -18 ], size: 6.5, color: MUTED, width: bounds.width, align: :center
    end
  end
end

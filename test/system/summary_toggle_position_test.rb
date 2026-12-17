# frozen_string_literal: true

require "application_system_test_case"

# The Forecast/Baseline and Amounts/Percentage controls sit in a fixed column:
# switching sides changes only the numbers and active state, not where the
# controls (or the header around them) sit.
class SummaryTogglePositionTest < ApplicationSystemTestCase
  setup do
    @admin = users(:admin_user)
    @project = organizations(:acme).projects.create!(name: "Toggle position #{SecureRandom.hex(3)}", currency: "AUD")
    @structure = @project.trade_disciplines.find_by!(code: "structure")
    trade = @structure.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                      finishes_on: Date.new(2027, 3, 31))
    trade.set_cost!(amount_cents: 600_000_00)
    @cash_flow = @project.cash_flows.create!(name: "Balanced", forecast_stance: "balanced", default: true)
  end

  teardown do
    @project&.destroy
  end

  def controls_rect
    page.evaluate_script(<<~JS)
      (() => {
        const r = document.querySelector("[data-summary-controls]").getBoundingClientRect()
        return { x: r.x, y: r.y, width: r.width, height: r.height }
      })()
    JS
  end

  def assert_controls_stay_put(before, after, context)
    %w[x y width height].each do |key|
      assert_in_delta before[key], after[key], 1.0,
                      "#{context}: controls #{key} moved from #{before[key]} to #{after[key]}"
    end
  end

  test "the side and mode controls stay put when switching Baseline and Forecast" do
    sign_in_as @admin

    [ [ 1024, 800 ], [ 390, 844 ] ].each do |width, height|
      resize_to(width, height) do
        visit summary_project_cash_flow_path(@project, @cash_flow)
        forecast_rect = controls_rect

        click_link "Baseline"
        assert_selector "span", text: /baseline as imported/, wait: 5
        baseline_rect = controls_rect
        assert_controls_stay_put forecast_rect, baseline_rect, "#{width}px"

        click_link "Amounts"
        assert_selector "span", text: /amounts in AUD/, wait: 5
        assert_controls_stay_put forecast_rect, controls_rect, "#{width}px after mode toggle"

        click_link "Forecast"
        assert_selector "span", text: /forecast · amounts/, wait: 5
        assert_controls_stay_put forecast_rect, controls_rect, "#{width}px back to forecast"
      end
    end
  end

  private

  def resize_to(width, height)
    original = page.current_window.size
    page.current_window.resize_to(width, height)
    yield
  ensure
    page.current_window.resize_to(*original) if original
  end
end

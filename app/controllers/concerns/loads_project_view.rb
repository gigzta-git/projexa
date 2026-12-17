# frozen_string_literal: true

# Everything a cash flow's project view shows in its stance: the projected total,
# tiles, trade links, delays, variations and the import summary.
module LoadsProjectView
  extend ActiveSupport::Concern

  private

  def load_project_view(cash_flow)
    @cash_flow = cash_flow
    @disciplines = @project.trade_disciplines.ordered
    @result = CashFlowForecast.new(@project).call
    @total_cents = @project.total_cents
    @delays = @project.delays.ordered_by_start
    @forecast = ProjectForecast.for(@project, result: @result, side: :forecast, cash_flow: @cash_flow)
    @programme_trades = @project.trades.joins(:activity_links).distinct.count
    @delay = @project.delays.new(kind: "weather", scope: "project", method: "stretch", days_lost: 1,
                                 starts_on: Date.current, finishes_on: Date.current)
    @variations = @project.project_variations.ordered.includes(:variation_activities)
    @variation = @project.project_variations.new(starts_on: Date.current, finishes_on: Date.current,
                                                 effect: "extend_pc")
  end
end

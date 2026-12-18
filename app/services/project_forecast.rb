# frozen_string_literal: true

# The projected total at completion for a project, under its forecast stance:
#
#   committed trades  (provisional sums excluded when the stance says so)
#   + contingency     (the stance's percentage of that)
#   = projected total
#
# Works on the baseline or on the forecast (the baseline with the project's recorded
# delays applied), so one screen can show both the commitment and where it lands now.
class ProjectForecast
  Result = Struct.new(:committed_cents, :provisional_cents, :contingency_cents,
                      :projected_cents, :contingency_pct, keyword_init: true) do
    def allowance? = contingency_cents.positive?
  end

  def self.for(project, result: nil, side: :forecast, cash_flow: nil)
    new(project, result: result || CashFlowForecast.new(project).call, side: side, cash_flow: cash_flow).call
  end

  # The provisional-sum trade money before any stance excludes it.
  def self.provisional_sum_cents(result, side: :forecast)
    cents = ->(row) { side == :baseline ? row.baseline_cents : row.forecast_cents }
    result.rows.select { |row| row.trade.trade_discipline.code == Project::PROVISIONAL_SUM_CODE }.sum(&cents)
  end

  # Rebuilds the projected total for a cash flow from the projects list's stored
  # summary, without running the full forecast again.
  def self.projected_from_summary(summary, cash_flow = nil)
    flow = cash_flow || CashFlow.new(forecast_stance: "balanced")
    total = summary["forecast_total_cents"].to_i
    provisional = summary["provisional_sum_cents"].to_i
    excluded = flow.include_provisional_sums ? 0 : provisional
    committed = total - excluded
    committed + (committed * flow.contingency_pct.to_d / 100).round
  end

  def initialize(project, result:, side:, cash_flow: nil)
    @project = project
    @result = result
    @side = side
    @cash_flow = cash_flow || project.default_cash_flow || CashFlow.new(forecast_stance: "balanced")
  end

  def call
    cents = ->(row) { @side == :baseline ? row.baseline_cents : row.forecast_cents }
    # The forecast total comes from the result itself: payment certificates re-shape
    # and re-total the forecast beyond the per-trade rows.
    total = @side == :baseline ? @result.baseline_total_cents : @result.forecast_total_cents
    provisional = self.class.provisional_sum_cents(@result, side: @side)
    excluded = @cash_flow.include_provisional_sums ? 0 : provisional
    committed = total - excluded
    contingency = (committed * @cash_flow.contingency_pct.to_d / 100).round

    Result.new(committed_cents: committed, provisional_cents: excluded,
               contingency_cents: contingency, projected_cents: committed + contingency,
               contingency_pct: @cash_flow.contingency_pct)
  end

  private

  def provisional_sum?(trade)
    trade.trade_discipline.code == Project::PROVISIONAL_SUM_CODE
  end
end

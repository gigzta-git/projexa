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

  def self.for(project, result: nil, side: :forecast)
    new(project, result: result || CashFlowForecast.new(project).call, side: side).call
  end

  def initialize(project, result:, side:)
    @project = project
    @result = result
    @side = side
  end

  def call
    cents = ->(row) { @side == :baseline ? row.baseline_cents : row.forecast_cents }
    # The forecast total comes from the result itself: payment certificates re-shape
    # and re-total the forecast beyond the per-trade rows.
    total = @side == :baseline ? @result.baseline_total_cents : @result.forecast_total_cents
    provisional = @result.rows.select { |row| provisional_sum?(row.trade) }.sum(&cents)
    excluded = @project.include_provisional_sums ? 0 : provisional
    committed = total - excluded
    contingency = (committed * @project.contingency_pct.to_d / 100).round

    Result.new(committed_cents: committed, provisional_cents: excluded,
               contingency_cents: contingency, projected_cents: committed + contingency,
               contingency_pct: @project.contingency_pct)
  end

  private

  def provisional_sum?(trade)
    trade.trade_discipline.code == Project::PROVISIONAL_SUM_CODE
  end
end

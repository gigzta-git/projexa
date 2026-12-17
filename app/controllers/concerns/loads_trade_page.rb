# frozen_string_literal: true

# Everything a trade's page shows: its money by month, the programme activities linked
# to it, the recorded delays that hit it and its own costed activities. Shared by
# TradesController#show and the activity form, which re-renders the page with its
# errors.
module LoadsTradePage
  extend ActiveSupport::Concern

  private

  def load_trade_page
    @discipline = @trade.trade_discipline
    @row = CashFlowForecast.new(@project).call.rows.find { |row| row.trade.id == @trade.id }
    @months = @row ? @row.baseline.sort.to_h : {}
    @activities = @trade.activities.order(:starts_on, :position).to_a
    @activity_query = params[:activity_query].to_s.strip
    @activity_results =
      if @activity_query.present?
        @project.activities.dated
                .where("lower(name) LIKE ?", "%#{@activity_query.downcase}%")
                .where.not(id: @trade.activity_ids)
                .order(:starts_on, :position)
                .limit(20)
                .to_a
      else
        []
      end
    # The recorded delays that hit this trade: project and discipline delays whose
    # window covers it, plus any delay recorded against this trade itself.
    @delays = @project.delays.ordered_by_start
                      .select { |delay| delay.trade_id == @trade.id || delay.days_for(@trade).positive? }
    @delay = @project.delays.new(kind: "weather", scope: "trade", method: "stretch", days_lost: 1,
                                 starts_on: Date.current, finishes_on: Date.current, trade: @trade)
    @trade_activities = @trade.trade_activities.order(:starts_on, :id).to_a
    @trade_activity ||= @trade.trade_activities.new(activity_defaults)
  end

  # A new activity starts from what is still unallocated of the trade's total; the
  # first one covers the whole trade with the trade's own dates and shape, so adding
  # it changes nothing until it is edited.
  def activity_defaults
    trade_activities = TradeActivity.where(trade_id: @trade.id)
    cap = @trade.budget_cents || @trade.total_cents
    remaining = [ cap - trade_activities.sum(:amount_cents), 0 ].max
    first = trade_activities.none?
    starts = @trade.starts_on || Date.current
    {
      name: nil,
      amount_cents: remaining,
      starts_on: starts,
      finishes_on: @trade.finishes_on || starts,
      spread: first ? (@trade.spread.presence || "even") : "even",
      occurs_on: first ? @trade.occurs_on : nil
    }
  end
end

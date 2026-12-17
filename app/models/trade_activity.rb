# frozen_string_literal: true

# One of the costed, dated activities a trade is broken down into. The trade's total is
# the cap: the sum of its activities can never go over it, and whatever the activities
# leave unclaimed stays on the trade as its remainder.
class TradeActivity < ApplicationRecord
  include ActivityLine

  belongs_to :trade, inverse_of: :trade_activities

  validate :within_trade_total

  after_save :reapply_to_trade
  after_destroy :reapply_to_trade
  after_commit :clear_project_summary
  before_destroy :remember_summary_project

  private

  # Activities never take a trade over its total. A trade that has already been pushed
  # over (its total lowered by hand) still allows edits that do not increase the overage.
  def within_trade_total
    return if trade.blank? || amount_cents.blank? || amount_cents.negative?

    cap = trade.budget_cents || trade.total_cents
    currency = trade.project.money_currency
    others = TradeActivity.where(trade_id: trade_id).where.not(id: id).sum(:amount_cents)
    new_sum = others + amount_cents
    previous_sum = others + (persisted? ? amount_cents_was.to_i : 0)
    return if new_sum <= cap || new_sum <= previous_sum

    errors.add(:base, "The activities would total #{Money.new(new_sum, currency).format} — " \
                      "#{Money.new(new_sum - cap, currency).format} more than the trade's total of " \
                      "#{Money.new(cap, currency).format}. Reduce another activity or raise the trade's total.")
  end

  def reapply_to_trade
    # The trade destroying its children is not an activity the user removed.
    return if destroyed_by_association.present?

    trade.reapply_activities!
  end

  def clear_project_summary
    project_id = @summary_project_id || trade&.trade_discipline&.project_id
    Project.clear_summary_for!(project_id)
  end

  def remember_summary_project
    @summary_project_id = trade&.trade_discipline&.project_id
  end
end

# frozen_string_literal: true

# A trade's link to the programme activity (or activities) that produce it.
class ActivityLink < ApplicationRecord
  ORIGINS = %w[imported manual].freeze

  belongs_to :trade
  belongs_to :activity

  validates :origin, inclusion: { in: ORIGINS }

  scope :imported, -> { where(origin: "imported") }
  scope :manual, -> { where(origin: "manual") }

  validates :activity_id, uniqueness: { scope: :trade_id }
  validate :activity_belongs_to_trades_project

  after_commit :clear_project_summary
  before_destroy :remember_summary_project

  private

  def clear_project_summary
    cash_flow_id = @summary_cash_flow_id || trade&.trade_discipline&.cash_flow_id
    CashFlow.clear_summary_for!(cash_flow_id)
  end

  def remember_summary_project
    @summary_cash_flow_id = trade&.trade_discipline&.cash_flow_id
  end

  def activity_belongs_to_trades_project
    return if activity.blank? || trade.blank?
    return if activity.cash_flow_id == trade.trade_discipline.cash_flow_id

    errors.add(:activity, "belongs to another cash flow")
  end
end

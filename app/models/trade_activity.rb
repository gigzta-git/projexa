# frozen_string_literal: true

# A trade's link to the programme activity (or activities) that produce it.
class TradeActivity < ApplicationRecord
  ORIGINS = %w[imported manual].freeze

  belongs_to :trade
  belongs_to :activity

  validates :origin, inclusion: { in: ORIGINS }

  scope :imported, -> { where(origin: "imported") }
  scope :manual, -> { where(origin: "manual") }

  validates :activity_id, uniqueness: { scope: :trade_id }
  validate :activity_belongs_to_trades_project

  private

  def activity_belongs_to_trades_project
    return if activity.blank? || trade.blank?
    return if activity.project_id == trade.project.id

    errors.add(:activity, "belongs to another project")
  end
end

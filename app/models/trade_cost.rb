# frozen_string_literal: true

# A trade's money: either one month of a spread, or a single amount for the whole
# scope on a date. The trade's total is the sum of these — never stored twice.
class TradeCost < ApplicationRecord
  BASIS = %w[monthly project_total].freeze
  ORIGINS = %w[imported client].freeze

  belongs_to :trade
  belongs_to :project_period, optional: true

  validates :basis, inclusion: { in: BASIS }
  validates :origin, inclusion: { in: ORIGINS }
  validates :amount_cents, presence: true, numericality: { only_integer: true }
  validate :shape_matches_basis
  validate :period_belongs_to_trades_project

  scope :monthly, -> { where(basis: "monthly") }
  scope :lump, -> { where(basis: "project_total") }

  private

  def shape_matches_basis
    if basis == "monthly"
      errors.add(:project_period, "is required for a monthly amount") if project_period.blank?
      errors.add(:occurs_on, "must be blank for a monthly amount") if occurs_on.present?
    else
      errors.add(:occurs_on, "is required for a whole-scope amount") if occurs_on.blank?
      errors.add(:project_period, "must be blank for a whole-scope amount") if project_period.present?
    end
  end

  def period_belongs_to_trades_project
    return if project_period.blank? || trade.blank?
    return if project_period.project_id == trade.project.id

    errors.add(:project_period, "belongs to another project")
  end
end

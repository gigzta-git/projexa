# frozen_string_literal: true

# One month of a project's cash flow. A trade's monthly money points at one of these.
class ProjectPeriod < ApplicationRecord
  belongs_to :cash_flow
  has_many :trade_costs, dependent: :destroy

  validates :starts_on, presence: true, uniqueness: { scope: :cash_flow_id }

  before_validation :normalise_starts_on
  before_save :set_label

  def project = cash_flow&.project

  def to_s = label.presence || starts_on.strftime("%b %y")

  private

  def normalise_starts_on
    self.starts_on = starts_on&.beginning_of_month
  end

  def set_label
    self.label ||= starts_on.strftime("%b %y")
  end
end

# frozen_string_literal: true

# A Trade Discipline — the sheet's top level: Excavation and Shoring, Structure,
# Facade, Fit Out, Services, Provisional Sum, Other, plus Preliminaries, the
# Commercial block (margin, one-offs) and the Variations block, which carry no work
# of their own.
class TradeDiscipline < ApplicationRecord
  SECTIONS = %w[construction preliminaries commercial variations].freeze

  belongs_to :cash_flow
  has_many :trades, -> { order(:position, :name) }, dependent: :destroy

  validates :name, presence: true
  validates :section, inclusion: { in: SECTIONS }

  scope :construction, -> { where(section: "construction") }
  scope :ordered, -> { order(:position, :name) }

  after_commit :clear_project_summary

  def project = cash_flow&.project

  def total_cents
    trades.joins(:trade_costs).sum("trade_costs.amount_cents")
  end

  private

  def clear_project_summary
    CashFlow.clear_summary_for!(cash_flow_id)
  end
end

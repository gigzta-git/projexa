# frozen_string_literal: true

# A real delay event on a project: days actually lost (weather today, other kinds
# later), the window they fell in, and which trades they hit. A delay stretches the
# affected trades — the same money over a longer stretch of time — because lost time
# moves work rather than adding to the contract.
class ProjectDelay < ApplicationRecord
  # Kinds of delay. Add a key here (and a label below) for any further kind.
  KINDS = %w[
    weather
    sequencing_changes
    onsite_delays
    loss_of_productivity
    construction_methodology_change
    latent_conditions
    approved_variations
  ].freeze
  KIND_LABELS = {
    "weather" => "Weather",
    "sequencing_changes" => "Sequencing changes",
    "onsite_delays" => "Onsite delays",
    "loss_of_productivity" => "Loss of productivity",
    "construction_methodology_change" => "Construction methodology change",
    "latent_conditions" => "Latent conditions (rock, asbestos)",
    "approved_variations" => "Approved variations"
  }.freeze

  SCOPES = %w[project discipline trade].freeze
  # Stored keys are internal; the UI names the effect on the PC date.
  METHODS = %w[stretch shift].freeze
  METHOD_LABELS = { "stretch" => "Extend PC Date", "shift" => "Hold PC Date" }.freeze

  belongs_to :cash_flow
  belongs_to :trade_discipline, optional: true
  belongs_to :trade, optional: true

  validates :starts_on, :finishes_on, presence: true
  # Half days are real (a wet morning); quarter days are not worth modelling.
  validates :days_lost, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 365 }
  validates :kind, inclusion: { in: KINDS }
  validates :scope, inclusion: { in: SCOPES }
  validates :method, inclusion: { in: METHODS }
  validate :finish_after_start
  validate :days_lost_in_half_days
  validate :discipline_matches_scope
  validate :discipline_belongs_to_project
  validate :trade_matches_scope
  validate :trade_belongs_to_project

  scope :newest_first, -> { order(starts_on: :desc, id: :desc) }
  scope :ordered_by_start, -> { order(:starts_on, :id) }

  after_commit :clear_project_summary

  def kind_label = KIND_LABELS[kind] || kind.to_s.humanize

  def method_label = METHOD_LABELS[method] || method.to_s.humanize

  # "2.5 days", "1 day" — trailing zeros dropped.
  def days_label
    whole = (days_lost.to_d % 1).zero?
    number = whole ? days_lost.to_i.to_s : format("%.2f", days_lost.to_d).sub(/0+\z/, "")
    "#{number} #{days_lost.to_d == 1 ? 'day' : 'days'}"
  end

  # Days this event takes from a trade: all of them when the trade's dates touch the
  # window and the event covers it, otherwise none.
  def days_for(trade)
    return 0 unless covers?(trade)
    return 0 unless in_scope?(trade)

    days_lost.to_d
  end

  def covers?(trade)
    return false if trade.starts_on.blank? || trade.finishes_on.blank?

    trade.starts_on <= finishes_on && trade.finishes_on >= starts_on
  end

  def in_scope?(trade)
    case scope
    when "project" then true
    when "discipline" then trade.trade_discipline_id == trade_discipline_id
    when "trade" then trade.id == trade_id
    else false
    end
  end

  # Who a delay applies to, in words: all trades, one discipline or one trade.
  def applies_to_label
    case scope
    when "discipline" then trade_discipline&.name || "one discipline"
    when "trade" then trade&.name || "one trade"
    else "all trades"
    end
  end

  private

  def clear_project_summary
    CashFlow.clear_summary_for!(cash_flow_id)
  end

  def project = cash_flow&.project

  def days_lost_in_half_days
    return if days_lost.blank?
    return if (days_lost.to_d * 2) % 1 == 0

    errors.add(:days_lost, "must be a whole or half day (0.5, 1, 1.5 …)")
  end

  def finish_after_start
    return if starts_on.blank? || finishes_on.blank?
    return if finishes_on >= starts_on

    errors.add(:finishes_on, "must be on or after the start")
  end

  def discipline_matches_scope
    return unless scope == "discipline"
    return if trade_discipline.present?

    errors.add(:trade_discipline, "is required when the delay is for one discipline")
  end

  def discipline_belongs_to_project
    return if trade_discipline.blank? || cash_flow.blank?
    return if trade_discipline.cash_flow_id == cash_flow_id

    errors.add(:trade_discipline, "belongs to another cash flow")
  end

  def trade_matches_scope
    if scope == "trade"
      errors.add(:trade, "is required when the delay is for one trade") if trade.blank?
    elsif trade.present?
      errors.add(:trade, "must be blank unless the delay is for one trade")
    end
  end

  def trade_belongs_to_project
    return if trade.blank? || cash_flow.blank?
    return if trade.trade_discipline.cash_flow_id == cash_flow_id

    errors.add(:trade, "belongs to another cash flow")
  end
end

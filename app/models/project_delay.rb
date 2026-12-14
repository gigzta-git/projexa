# frozen_string_literal: true

# A real delay event on a project: days actually lost (weather today, other kinds
# later), the window they fell in, and which trades they hit. A delay stretches the
# affected trades — the same money over a longer stretch of time — because lost time
# moves work rather than adding to the contract.
class ProjectDelay < ApplicationRecord
  # Kinds of delay. Weather is the first; add a key here (and a label below) for
  # industrial action, supply, approvals, and the rest.
  KINDS = %w[weather].freeze
  KIND_LABELS = { "weather" => "Weather" }.freeze

  SCOPES = %w[project discipline].freeze
  METHODS = %w[stretch shift].freeze

  belongs_to :project
  belongs_to :trade_discipline, optional: true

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

  scope :newest_first, -> { order(starts_on: :desc, id: :desc) }
  scope :ordered_by_start, -> { order(:starts_on, :id) }

  def kind_label = KIND_LABELS[kind] || kind.to_s.humanize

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
    scope == "project" || trade.trade_discipline_id == trade_discipline_id
  end

  private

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
    return if trade_discipline.blank? || project.blank?
    return if trade_discipline.project_id == project_id

    errors.add(:trade_discipline, "belongs to another project")
  end
end

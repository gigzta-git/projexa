# frozen_string_literal: true

# An approved addition or variation to the contract: its cost is added to the
# project's forecast cash, spread evenly over the months in its window. Extend PC
# Date also lets the project's completion date move out to the variation's finish
# when that is later; Hold PC Date leaves the completion date where it is.
class ProjectVariation < ApplicationRecord
  EFFECTS = %w[extend_pc hold_pc].freeze
  EFFECT_LABELS = { "extend_pc" => "Extend PC Date", "hold_pc" => "Hold PC Date" }.freeze

  belongs_to :project

  validates :description, presence: true
  validates :amount_cents, presence: true, numericality: { only_integer: true, other_than: 0 }
  validates :starts_on, :finishes_on, presence: true
  validates :effect, inclusion: { in: EFFECTS }
  validate :finish_after_start

  scope :ordered, -> { order(:starts_on, :finishes_on, :id) }
  scope :extending_pc, -> { where(effect: "extend_pc") }

  after_commit :clear_project_summary
  before_destroy :remember_summary_project

  def effect_label = EFFECT_LABELS[effect] || effect.to_s.humanize

  def window_label
    "#{starts_on.strftime('%d %b %y')} → #{finishes_on.strftime('%d %b %y')}"
  end

  private

  def finish_after_start
    return if starts_on.blank? || finishes_on.blank?
    return if finishes_on >= starts_on

    errors.add(:finishes_on, "must be on or after the start")
  end

  def clear_project_summary
    Project.clear_summary_for!(@summary_project_id || project_id)
  end

  def remember_summary_project
    @summary_project_id = project_id
  end
end

# frozen_string_literal: true

# One of a project's cash flows: a named view of the shared plan with its own
# forecast stance (the allowance and whether provisional sums count). The project
# keeps one cash flow marked default for plain project links and the projects list.
class CashFlow < ApplicationRecord
  # How committed trades become the projected total at completion.
  STANCES = {
    "aggressive" => { "contingency_pct" => 0.0, "include_provisional_sums" => false },
    "balanced" => { "contingency_pct" => 2.5, "include_provisional_sums" => true },
    "conservative" => { "contingency_pct" => 5.0, "include_provisional_sums" => true },
    "custom" => nil
  }.freeze
  STANCE_LABELS = {
    "aggressive" => "Aggressive — 0% allowance, provisional sums excluded",
    "balanced" => "Balanced — 2.5% allowance, provisional sums included",
    "conservative" => "Conservative — 5% allowance, provisional sums included",
    "custom" => "Custom — set the allowance yourself"
  }.freeze
  DEFAULT_NAME = "Balanced"

  belongs_to :project

  validates :name, presence: true, uniqueness: { scope: :project_id, case_sensitive: false }
  validates :forecast_stance, inclusion: { in: STANCES.keys }
  validates :contingency_pct, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 100 }

  scope :ordered, -> { order(default: :desc, id: :asc) }

  before_validation :apply_stance, if: :forecast_stance_changed?
  before_validation :mark_first_as_default, on: :create
  after_destroy :promote_replacement_default
  after_commit :clear_project_summary

  def stance_label = forecast_stance.to_s.humanize

  # Makes this the project's default cash flow (the one the projects list and plain
  # project links show).
  def make_default!
    transaction do
      CashFlow.where(project_id: project_id).where.not(id: id).update_all(default: false)
      update!(default: true)
    end
    self
  end

  private

  # Choosing a stance fills its two settings; "custom" keeps whatever is there.
  def apply_stance
    preset = STANCES[forecast_stance]
    return unless preset

    self.contingency_pct = preset["contingency_pct"]
    self.include_provisional_sums = preset["include_provisional_sums"]
  end

  def mark_first_as_default
    self.default = true unless CashFlow.where(project_id: project_id).exists?
  end

  # Removing the default leaves the oldest remaining cash flow as the default.
  def promote_replacement_default
    return unless default?
    return if destroyed_by_association.present?

    CashFlow.where(project_id: project_id).order(:id).first&.update!(default: true)
  end

  def clear_project_summary
    Project.clear_summary_for!(project_id)
  end
end

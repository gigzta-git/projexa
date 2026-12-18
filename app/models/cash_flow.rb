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
  belongs_to :owner, class_name: "User"
  has_many :cash_flow_shares, dependent: :destroy
  has_many :shared_with_users, through: :cash_flow_shares, source: :user

  before_validation :assign_owner, on: :create

  validates :name, presence: true, uniqueness: { scope: :project_id, case_sensitive: false }
  validates :forecast_stance, inclusion: { in: STANCES.keys }
  validates :contingency_pct, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 100 }
  validate :owner_belongs_to_project_organization

  scope :ordered, -> { order(default: :desc, id: :asc) }

  # What a person can open: admins see every cash flow; a member or client sees
  # the ones they own and the ones explicitly shared with them.
  scope :visible_to, ->(user) {
    if user.nil?
      none
    elsif user.staff?
      all
    else
      shared_ids = CashFlowShare.where(user_id: user.id).select(:cash_flow_id)
      where(owner_id: user.id).or(where(id: shared_ids))
    end
  }

  before_validation :apply_stance, if: :forecast_stance_changed?
  before_validation :mark_first_as_default, on: :create
  after_destroy :promote_replacement_default
  after_commit :clear_project_summary

  def stance_label = forecast_stance.to_s.humanize

  def visible_to?(user)
    return false unless user
    return true if user.staff?
    return true if owner_id == user.id

    cash_flow_shares.exists?(user_id: user.id)
  end

  # Whether this person may manage who else can see the cash flow.
  def shareable_by?(user)
    return false unless user
    user.staff? || owner_id == user.id
  end

  # People this cash flow can be shared with: members and clients who already
  # have access to its project, apart from the owner (who always has it).
  def shareable_users
    project.members.where(role: %w[member client]).where.not(id: owner_id).order(:username)
  end

  # Makes this the default cash flow for its owner (the one their project links
  # and list view prefer).
  def make_default!
    transaction do
      CashFlow.where(project_id: project_id, owner_id: owner_id).where.not(id: id).update_all(default: false)
      update!(default: true)
    end
    self
  end

  private

  def assign_owner
    self.owner ||= project&.organization&.users&.find_by(role: :admin) ||
                   project&.organization&.users&.order(:id)&.first
  end

  def owner_belongs_to_project_organization
    return if owner.blank? || project.blank?
    return if owner.organization_id.present? && owner.organization_id == project.organization_id

    errors.add(:owner, "must belong to the project's organization")
  end

  # Choosing a stance fills its two settings; "custom" keeps whatever is there.
  def apply_stance
    preset = STANCES[forecast_stance]
    return unless preset

    self.contingency_pct = preset["contingency_pct"]
    self.include_provisional_sums = preset["include_provisional_sums"]
  end

  def mark_first_as_default
    self.default = true unless CashFlow.where(project_id: project_id, owner_id: owner_id).exists?
  end

  # Removing an owner's default leaves their oldest remaining cash flow as default.
  def promote_replacement_default
    return unless default?
    return if destroyed_by_association.present?

    CashFlow.where(project_id: project_id, owner_id: owner_id).order(:id).first&.update!(default: true)
  end

  def clear_project_summary
    Project.clear_summary_for!(project_id)
  end
end

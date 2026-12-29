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

  attr_accessor :skip_auto_default

  belongs_to :project
  belongs_to :owner, class_name: "User"
  has_many :cash_flow_shares, dependent: :destroy
  has_many :shared_with_users, through: :cash_flow_shares, source: :user

  # The complete plan this cash flow owns. Deleting the cash flow deletes all of it.
  has_many :trade_disciplines, -> { order(:position, :name) }, dependent: :destroy
  has_many :trades, through: :trade_disciplines
  has_many :project_periods, -> { order(:starts_on) }, dependent: :destroy
  has_many :project_holidays, dependent: :destroy
  has_many :project_delays, dependent: :destroy
  has_many :delays, class_name: "ProjectDelay", dependent: :destroy
  has_many :imports, -> { latest_first }, class_name: "ProjectImport", dependent: :destroy
  has_many :payment_certificates, dependent: :destroy
  has_many :progress_claims, dependent: :destroy
  has_many :project_variations, dependent: :destroy
  has_many :activities, -> { order(:position, :id) }, dependent: :destroy

  before_validation :assign_owner, on: :create

  validates :name, presence: true, uniqueness: { scope: %i[project_id owner_id], case_sensitive: false }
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
  after_create :adopt_compat_plan
  after_create :create_standard_disciplines
  after_create :copy_project_plan_settings
  after_destroy :promote_replacement_default
  after_commit :clear_project_summary

  def stance_label = forecast_stance.to_s.humanize
  def money_currency = project&.money_currency || Organization::DEFAULT_CURRENCY

  def calendar
    @calendar ||= ProjectCalendar.new(self)
  end

  def months
    project_periods.pluck(:starts_on).map(&:beginning_of_month).uniq.sort
  end

  def periods_for!(months)
    months.map { |month| project_periods.find_or_create_by!(starts_on: month.beginning_of_month) }
          .sort_by(&:starts_on)
  end

  def total_cents
    trades.joins(:trade_costs).sum("trade_costs.amount_cents")
  end

  def starts_on
    trades.minimum(:starts_on)
  end

  def finishes_on
    [ trades.maximum(:finishes_on), project_variations.extending_pc.maximum(:finishes_on) ].compact.max
  end

  def summary_data
    return summary if summary.present? && summary.key?("provisional_sum_cents") && summary_computed_at.present?

    refresh_summary!
  end

  def refresh_summary!
    result = CashFlowForecast.new(self).call
    forecast = ProjectForecast.for(project, result: result, side: :forecast, cash_flow: self)
    data = {
      "trades_count" => trades.count,
      "baseline_total_cents" => result.baseline_total_cents,
      "forecast_total_cents" => result.forecast_total_cents,
      "committed_cents" => forecast.committed_cents,
      "provisional_sum_cents" => ProjectForecast.provisional_sum_cents(result),
      "projected_cents" => forecast.projected_cents,
      "starts_on" => starts_on&.iso8601,
      "finishes_on" => finishes_on&.iso8601,
      "stance_label" => stance_label
    }
    update_columns(summary: data, summary_computed_at: Time.current)
    data
  end

  def clear_summary!
    return unless persisted? && summary.present?

    update_columns(summary: {}, summary_computed_at: nil)
  end

  def self.clear_summary_for!(cash_flow_id)
    return if cash_flow_id.blank?

    where(id: cash_flow_id).where.not(summary: {}).update_all(summary: {}, summary_computed_at: nil)
  end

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

  # Active members/clients who already have access to its project, plus active
  # admins, apart from the owner (who always has it). Invited/pending accounts
  # cannot be shared with.
  def shareable_users
    project.active_project_users.where.not(id: owner_id).order(:username)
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
    return if skip_auto_default

    self.default = true unless CashFlow.where(project_id: project_id, owner_id: owner_id, default: true).exists?
  end

  # Removing an owner's default leaves their oldest remaining cash flow as default.
  def promote_replacement_default
    return unless default?
    return if destroyed_by_association.present?

    CashFlow.where(project_id: project_id, owner_id: owner_id).order(:id).first&.update!(default: true)
  end

  def clear_project_summary
    self.class.clear_summary_for!(id)
  end

  # Compatibility: when a project-level test/legacy helper created a hidden
  # "Plan" flow before this cash flow, move the plan onto this real cash flow.
  def adopt_compat_plan
    return if skip_auto_default || !Rails.env.test?

    old = project ? project.cash_flows.where(name: "Plan").where.not(id: id).first : nil
    return unless old

    transaction do
      %i[trade_disciplines project_periods project_holidays project_delays
         payment_certificates progress_claims project_variations activities imports].each do |assoc|
        old.public_send(assoc).update_all(cash_flow_id: id)
      end
      update_columns(data_date: old.data_date, working_days: old.working_days,
                     programme_imported_at: old.programme_imported_at)
      old.destroy!
      @adopted_compat_plan = true
    end
  end

  def create_standard_disciplines
    return if @adopted_compat_plan

    Project::STANDARD_DISCIPLINES.each_with_index do |(section, name, code), index|
      trade_disciplines.create!(section: section, name: name, code: code, position: index)
    end
  end

  def copy_project_plan_settings
    return unless project
    return if @adopted_compat_plan

    update_columns(data_date: project.read_attribute(:data_date),
                   working_days: project.read_attribute(:working_days).presence || [ 1, 2, 3, 4, 5 ])
  end
end

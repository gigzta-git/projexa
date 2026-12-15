# frozen_string_literal: true

# A project: the trade structure (Trade Disciplines → trades), the money those
# trades carry month by month, the programme that dates them, and the recorded delay
# events that stretch the forecast.
class Project < ApplicationRecord
  # The sheet's general structure. A new project starts with it so a client can add
  # trades straight away; an import fills the same disciplines with trades.
  STANDARD_DISCIPLINES = [
    [ "construction", "Excavation and Shoring", "excavation-and-shoring" ],
    [ "construction", "Structure", "structure" ],
    [ "construction", "Facade", "facade" ],
    [ "construction", "Fit Out", "fit-out" ],
    [ "construction", "Services", "services" ],
    [ "construction", "Provisional Sum", "provisional-sum" ],
    [ "construction", "Other", "other" ],
    [ "preliminaries", "Preliminaries", "preliminaries" ],
    [ "commercial", "Commercial", "commercial" ]
  ].freeze

  # The stance is one project-level switch: it sets the contingency allowance on the
  # projected total at completion and whether provisional sums are counted. "custom"
  # leaves both numbers editable.
  STANCES = {
    "aggressive" => { "contingency_pct" => 0.0, "include_provisional_sums" => false },
    "balanced" => { "contingency_pct" => 2.5, "include_provisional_sums" => true },
    "conservative" => { "contingency_pct" => 5.0, "include_provisional_sums" => true },
    "custom" => nil
  }.freeze
  PROVISIONAL_SUM_CODE = "provisional-sum"

  belongs_to :organization
  has_many :project_memberships, dependent: :destroy
  has_many :members, through: :project_memberships, source: :user

  has_many :trade_disciplines, -> { order(:position, :name) }, dependent: :destroy
  has_many :trades, through: :trade_disciplines
  has_many :project_periods, -> { order(:starts_on) }, dependent: :destroy
  has_many :project_holidays, dependent: :destroy
  # The project's recorded delay events (weather days actually lost, and later
  # other kinds). Applied to the baseline to give the cash forecast.
  has_many :project_delays, dependent: :destroy
  # One row per import, so the page can report what the last upload did.
  has_many :imports, -> { latest_first }, class_name: "ProjectImport", dependent: :destroy
  has_many :delays, class_name: "ProjectDelay", dependent: :destroy
  # Payment schedules / certificates received: the certified actuals for the forecast.
  has_many :payment_certificates, dependent: :destroy
  # Approved additions and variations: extra (or deducted) cost added to the forecast.
  has_many :project_variations, dependent: :destroy
  has_many :activities, -> { order(:position, :id) }, dependent: :destroy

  validates :name, presence: true, uniqueness: { scope: :organization_id, case_sensitive: false }
  validates :currency, presence: true

  # The currency this project's money is shown in: its own when it sets one,
  # otherwise the organization's, otherwise AUD.
  def money_currency
    currency.presence || organization&.resolved_currency || Organization::DEFAULT_CURRENCY
  end
  validates :forecast_stance, inclusion: { in: STANCES.keys }
  validates :contingency_pct, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 100 }

  before_validation :apply_stance, if: :forecast_stance_changed?
  after_create :create_standard_disciplines

  # Days lost to recorded delays, across every event.
  def delay_days = delays.sum(&:days_lost)

  # Every month the project's money touches, as month-start dates, ascending.
  def months
    project_periods.pluck(:starts_on).map(&:beginning_of_month).uniq.sort
  end

  def calendar
    @calendar ||= ProjectCalendar.new(self)
  end

  # Ensures a ProjectPeriod exists for each month given, and returns them in order.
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

  # The project's end date (PC date): the latest trade finish, extended further by
  # any Extend PC Date variation whose finish is later. Hold PC Date variations never
  # move it.
  def finishes_on
    [ trades.maximum(:finishes_on), project_variations.extending_pc.maximum(:finishes_on) ].compact.max
  end

  # Choosing a stance fills its two settings; "custom" keeps whatever is there.
  def apply_stance
    preset = STANCES[forecast_stance]
    return if preset.nil?

    self.contingency_pct = preset["contingency_pct"]
    self.include_provisional_sums = preset["include_provisional_sums"]
  end

  def stance_label = forecast_stance.humanize

  # --- Stored summary for the projects list --------------------------------
  # Building a full forecast for every project on every list view is too much work
  # at scale. The list reads this small snapshot; it is cleared whenever anything
  # behind it changes (trade, cost, delay, certificate, holiday, stance, dates) and
  # recomputed lazily the next time the list asks for it.
  after_commit :clear_summary!, on: :update

  def summary_data
    return summary if summary.present? && summary_computed_at.present?

    refresh_summary!
  end

  # Computes and stores the snapshot: the same CashFlowForecast / ProjectForecast
  # numbers the project page shows, plus the few facts the list displays.
  def refresh_summary!
    result = CashFlowForecast.new(self).call
    forecast = ProjectForecast.for(self, result: result, side: :forecast)
    data = {
      "trades_count" => trades.count,
      "baseline_total_cents" => result.baseline_total_cents,
      "forecast_total_cents" => result.forecast_total_cents,
      "committed_cents" => forecast.committed_cents,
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

  # Used by the child records' callbacks: one UPDATE, and none at all once the
  # summary is already clear.
  def self.clear_summary_for!(project_id)
    return if project_id.blank?

    where(id: project_id).where.not(summary: {}).update_all(summary: {}, summary_computed_at: nil)
  end

  private

  def create_standard_disciplines
    STANDARD_DISCIPLINES.each_with_index do |(section, name, code), index|
      trade_disciplines.create!(section: section, name: name, code: code, position: index)
    end
  end
end

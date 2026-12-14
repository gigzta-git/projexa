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
  has_many :activities, -> { order(:position, :id) }, dependent: :destroy

  validates :name, presence: true, uniqueness: { scope: :organization_id, case_sensitive: false }
  validates :currency, presence: true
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

  def finishes_on
    trades.maximum(:finishes_on)
  end

  # Choosing a stance fills its two settings; "custom" keeps whatever is there.
  def apply_stance
    preset = STANCES[forecast_stance]
    return if preset.nil?

    self.contingency_pct = preset["contingency_pct"]
    self.include_provisional_sums = preset["include_provisional_sums"]
  end

  def stance_label = forecast_stance.humanize

  private

  def create_standard_disciplines
    STANDARD_DISCIPLINES.each_with_index do |(section, name, code), index|
      trade_disciplines.create!(section: section, name: name, code: code, position: index)
    end
  end
end

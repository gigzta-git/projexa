# frozen_string_literal: true

# One trade under a Trade Discipline, with the money it carries and how a change to
# its dates should be costed.
class Trade < ApplicationRecord
  ORIGINS = %w[imported client].freeze
  # How the trade's total sits across its months: evenly, on an S-curve (slow start,
  # peak in the middle, slow tail), or as one amount on a date.
  SPREADS = %w[even s_curve on_date].freeze

  belongs_to :trade_discipline
  has_one :project, through: :trade_discipline
  has_many :trade_costs, dependent: :destroy
  # Delays recorded against this trade only (the project's whole-project and
  # discipline delays live on the project).
  has_many :project_delays, dependent: :destroy
  # The programme activities this trade's work comes from; their span becomes its dates.
  has_many :trade_activities, dependent: :destroy
  has_many :activities, through: :trade_activities

  validates :name, presence: true
  validates :origin, inclusion: { in: ORIGINS }
  validates :spread, inclusion: { in: SPREADS }, allow_nil: true
  validate :finish_after_start

  scope :ordered, -> { order(:position, :name) }
  scope :with_costs, -> { joins(:trade_costs).distinct }

  after_commit :clear_project_summary
  before_destroy :remember_summary_project

  def total_cents
    trade_costs.sum(:amount_cents)
  end

  # The trade's budget is its original total as imported/entered; monthly cell edits
  # keep it fixed and compare the row's sum against it.
  def over_budget?
    budget_cents.present? && total_cents > budget_cents
  end

  def over_budget_cents
    return 0 if budget_cents.blank?

    [ total_cents - budget_cents, 0 ].max
  end

  # True when the trade's dates were set from linked programme activities.
  def programme_dated? = activities.exists?

  # True when the client linked activities by hand, which an import must not undo.
  def manually_linked? = trade_activities.manual.exists?

  # Curating a trade's links by hand hands them to the client: every link it has now
  # becomes manual, so the next programme import leaves this trade alone.
  def claim_manual_links!
    trade_activities.update_all(origin: "manual")
  end

  # Takes its dates from the linked activities: earliest start, latest finish.
  def apply_programme_dates!
    spans = activities.dated.pluck(:starts_on, :finishes_on)
    return false if spans.empty?

    update!(starts_on: spans.map(&:first).min, finishes_on: spans.map(&:last).max)
    true
  end

  # Working days the trade currently spans.
  def working_days
    return 0 if starts_on.blank? || finishes_on.blank?

    project.calendar.working_days_between(starts_on, finishes_on)
  end

  # Lays the trade's money down across the months it spans — evenly or on an
  # S-curve — or as one amount for the whole scope on a date. Replaces whatever
  # was there, and records which spread it used.
  # `reset_budget` is true when the amount itself is being replaced (new trade,
  # Edit trade with an amount); a date-only re-spread keeps the existing budget.
  def set_cost!(amount_cents:, spread: "even", occurs_on: nil, reset_budget: true)
    spread = SPREADS.include?(spread.to_s) ? spread.to_s : "even"
    amount_cents = amount_cents.to_i

    transaction do
      trade_costs.destroy_all
      update_columns(spread: spread, budget_cents: reset_budget ? amount_cents : budget_cents)
      return self if amount_cents.zero?

      months = spread == "on_date" ? [] : project.calendar.months_between(starts_on, finishes_on)
      if months.any?
        periods = project.periods_for!(months)
        weights = spread == "s_curve" ? s_curve_weights(months.size) : Array.new(months.size, 1.0)
        MoneySplitter.allocate(amount_cents, weights).each_with_index do |cents, index|
          trade_costs.create!(basis: "monthly", project_period: periods[index], amount_cents: cents,
                              origin: origin)
        end
      else
        trade_costs.create!(basis: "project_total", occurs_on: occurs_on || starts_on || project.data_date || Date.current,
                            amount_cents: amount_cents, origin: origin)
      end
    end
    self
  end

  # Sets the trade's cash for one month (a month-start date) to amount_cents without
  # touching the other months. A single on-date lump is converted to monthly rows
  # first (its date's month keeps the lump, unless that is the edited month, which
  # takes the new amount). Clearing a month to zero removes that month's cost.
  def adjust_month!(month:, amount_cents:)
    month = month.beginning_of_month
    amount_cents = amount_cents.to_i

    transaction do
      # A trade imported before budgets were tracked: its pre-edit total becomes the
      # budget so the first cell edit can still flag going over it.
      update_columns(budget_cents: total_cents) if budget_cents.nil?
      lumps = trade_costs.lump.to_a
      lumps.each do |lump|
        if lump.occurs_on.beginning_of_month == month
          lump.destroy!
        else
          lump_month = lump.occurs_on.beginning_of_month
          period = project.periods_for!([ lump_month ]).first
          trade_costs.create!(basis: "monthly", project_period: period,
                              amount_cents: lump.amount_cents, origin: lump.origin)
          lump.destroy!
        end
      end
      update_columns(spread: "even") if lumps.any? && !spread.in?(%w[even s_curve])

      period = project.periods_for!([ month ]).first
      existing = trade_costs.monthly.joins(:project_period)
                             .where(project_periods: { starts_on: month }).first
      if amount_cents.zero?
        existing&.destroy!
      elsif existing
        existing.update!(amount_cents: amount_cents)
      else
        trade_costs.create!(basis: "monthly", project_period: period,
                            amount_cents: amount_cents, origin: origin)
      end
      reload
    end
    self
  end

  private

  def clear_project_summary
    project_id = @summary_project_id || trade_discipline&.project_id
    Project.clear_summary_for!(project_id)
  end

  def remember_summary_project
    @summary_project_id = trade_discipline&.project_id
  end

  # Share of the total each month carries on an S-curve: the cumulative smoothstep
  # S(t) = 3t² − 2t³ sampled at the month boundaries, so the trade starts slowly,
  # spends fastest through its middle and tails off at the finish. Sums to 1.
  def s_curve_weights(count)
    cumulative = ->(t) { t <= 0 ? 0.0 : t >= 1 ? 1.0 : t * t * (3 - 2 * t) }
    Array.new(count) { |index| cumulative.call((index + 1).to_f / count) - cumulative.call(index.to_f / count) }
  end

  def finish_after_start
    return if starts_on.blank? || finishes_on.blank?
    return if finishes_on >= starts_on

    errors.add(:finishes_on, "must be on or after the start date")
  end
end

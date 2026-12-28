# frozen_string_literal: true

# One trade under a Trade Discipline, with the money it carries and how a change to
# its dates should be costed.
class Trade < ApplicationRecord
  ORIGINS = %w[imported client].freeze
  # How the trade's total sits across its months: evenly, on an S-curve (slow start,
  # peak in the middle, slow tail), or as one amount on a date.
  SPREADS = %w[even s_curve on_date].freeze

  belongs_to :trade_discipline
  has_one :cash_flow, through: :trade_discipline
  has_one :project, through: :cash_flow
  has_many :trade_costs, dependent: :destroy
  # Delays recorded against this trade only (the project's whole-project and
  # discipline delays live on the project).
  has_many :project_delays, dependent: :destroy
  # The programme activities linked to this trade; their span helps date the trade.
  has_many :activity_links, dependent: :destroy
  has_many :activities, through: :activity_links
  # The client's own costed, dated activities under this trade: they split its total
  # and set its dates.
  has_many :trade_activities, dependent: :destroy

  validates :name, presence: true
  validates :origin, inclusion: { in: ORIGINS }
  validates :spread, inclusion: { in: SPREADS }, allow_nil: true
  validate :finish_after_start

  scope :ordered, -> { order(:position, :name) }
  scope :with_costs, -> { joins(:trade_costs).distinct }

  after_commit :clear_project_summary
  before_destroy :remember_summary_project

  def cash_flow = trade_discipline&.cash_flow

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

  # True when the client added costed activities of its own to this trade.
  def own_activities?
    trade_activities.loaded? ? trade_activities.any? : trade_activities.exists?
  end

  # True when the client linked activities by hand, which an import must not undo.
  def manually_linked? = activity_links.manual.exists?

  # Curating a trade's links by hand hands them to the client: every link it has now
  # becomes manual, so the next programme import leaves this trade alone.
  def claim_manual_links!
    activity_links.update_all(origin: "manual")
  end

  # Takes its dates from every dated activity on the trade — its own activities and
  # the programme activities linked to it: earliest start, latest finish.
  def apply_activity_dates!
    spans = TradeActivity.where(trade_id: id).dated.pluck(:starts_on, :finishes_on)
    spans += activities.dated.pluck(:starts_on, :finishes_on)
    return false if spans.empty?

    update!(starts_on: spans.map(&:first).min, finishes_on: spans.map(&:last).max)
    true
  end

  # After a trade's own activity changes: dates come from the activities, and the
  # month-by-month money is rebuilt from them plus what they leave unclaimed.
  def reapply_activities!
    transaction do
      apply_activity_dates!
      relay_activity_costs!
    end
  end

  # Rebuilds the trade's cash rows from its activities. Each activity's cost sits over
  # its own months (or on its date), and whatever the activities leave of the trade's
  # total stays on the trade itself, laid down by the trade's own spread.
  def relay_activity_costs!
    transaction do
      cap = budget_cents || total_cents
      update_columns(budget_cents: cap) if budget_cents.nil?
      lump_date = occurs_on
      trade_costs.destroy_all

      activities = TradeActivity.where(trade_id: id).to_a
      monthly = Hash.new(0)
      lumps = Hash.new(0)
      allocated_cents = 0
      activities.each do |activity|
        next unless activity.amount_cents.to_i.positive?

        if activity.has_cash_dates?
          allocate_activity_costs(activity, monthly, lumps)
        else
          activity.monthly_amounts(cash_flow.calendar).each { |month, cents| monthly[month] += cents }
        end
        allocated_cents += activity.amount_cents.to_i
      end

      remainder = cap - allocated_cents
      lay_remainder(remainder, monthly, lumps, lump_date) if remainder.positive?

      write_relayed_costs(monthly, lumps)
    end
    self
  end

  # Working days the trade currently spans.
  def working_days
    return 0 if starts_on.blank? || finishes_on.blank?

    cash_flow.calendar.working_days_between(starts_on, finishes_on)
  end

  # Lays the trade's money down across the months it spans — evenly or on an
  # S-curve — or as one amount for the whole scope on a date. Replaces whatever
  # was there, and records which spread it used.
  # `reset_budget` is true when the amount itself is being replaced (new trade,
  # Edit trade with an amount); a date-only re-spread keeps the existing budget.
  def set_cost!(amount_cents:, spread: "even", occurs_on: nil, reset_budget: true)
    spread = SPREADS.include?(spread.to_s) ? spread.to_s : "even"
    amount_cents = amount_cents.to_i
    lands_on = occurs_on || starts_on || cash_flow.data_date || Date.current

    transaction do
      trade_costs.destroy_all
      update_columns(spread: spread, occurs_on: spread == "on_date" ? lands_on : nil,
                     budget_cents: reset_budget ? amount_cents : budget_cents)
      return self if amount_cents.zero?

      months = spread == "on_date" ? [] : cash_flow.calendar.months_between(starts_on, finishes_on)
      if months.any?
        periods = cash_flow.periods_for!(months)
        weights = spread == "s_curve" ? MoneySplitter.s_curve_weights(months.size) : Array.new(months.size, 1.0)
        MoneySplitter.allocate(amount_cents, weights).each_with_index do |cents, index|
          trade_costs.create!(basis: "monthly", project_period: periods[index], amount_cents: cents,
                              origin: origin)
        end
      else
        trade_costs.create!(basis: "project_total", occurs_on: lands_on,
                            amount_cents: amount_cents, origin: origin)
      end
    end
    self
  end

  # Sets the trade's cash for one month (a month-start date) to amount_cents without
  # touching the other months. A single on-date lump is converted to monthly rows
  # first (its date's month keeps the lump, unless that is the edited month, which
  # takes the new amount). Clearing a month to zero removes that month's cost.
  #
  # With balance_to_budget: true, increasing a month uses any available headroom
  # first, then reduces the other months proportionally so the trade never exceeds
  # its budget. Returns false and rolls back when the month's amount itself exceeds
  # the budget.
  def adjust_month!(month:, amount_cents:, balance_to_budget: false)
    month = month.beginning_of_month
    amount_cents = amount_cents.to_i
    balanced = true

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
          period = cash_flow.periods_for!([ lump_month ]).first
          trade_costs.create!(basis: "monthly", project_period: period,
                              amount_cents: lump.amount_cents, origin: lump.origin)
          lump.destroy!
        end
      end
      update_columns(spread: "even") if lumps.any? && !spread.in?(%w[even s_curve])

      existing = trade_costs.monthly.joins(:project_period)
                             .where(project_periods: { starts_on: month }).first

      if balance_to_budget
        cap_cents = budget_cents.to_i
        if amount_cents > cap_cents
          balanced = false
          raise ActiveRecord::Rollback
        end

        others = trade_costs.monthly.joins(:project_period)
                            .where.not(project_periods: { starts_on: month })
                            .includes(:project_period).to_a
        current_cell_cents = existing&.amount_cents.to_i
        other_total = others.sum { |cost| cost.amount_cents.to_i }
        current_total = current_cell_cents + other_total
        difference = amount_cents - current_cell_cents
        target_total = if difference >= 0
                         [ current_total + difference, cap_cents ].min
        elsif current_total <= cap_cents
                         current_total
        else
                         [ current_total + difference, cap_cents ].max
        end
        desired_other_total = target_total - amount_cents
        if desired_other_total.negative?
          balanced = false
          raise ActiveRecord::Rollback
        end

        if others.any? && desired_other_total != other_total
          weights = others.map { |cost| [ cost.amount_cents.to_i, 0 ].max }
          allocations = MoneySplitter.allocate(desired_other_total, weights)
          others.each_with_index do |cost, index|
            if allocations[index].zero?
              cost.destroy!
            elsif cost.amount_cents != allocations[index]
              cost.update!(amount_cents: allocations[index])
            end
          end
        end
      end

      period = cash_flow.periods_for!([ month ]).first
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
    balanced ? self : false
  end

  private

  # One activity's cost: across the months it spans by its own spread, or as one
  # amount on its date.
  def allocate_activity_costs(activity, monthly, lumps)
    months = activity.spread == "on_date" ? [] : cash_flow.calendar.months_between(activity.starts_on, activity.finishes_on)
    if months.empty?
      lumps[activity.occurs_on_date] += activity.amount_cents.to_i
      return
    end

    weights = activity.spread == "s_curve" ? MoneySplitter.s_curve_weights(months.size) : Array.new(months.size, 1.0)
    MoneySplitter.allocate(activity.amount_cents.to_i, weights).each_with_index do |cents, index|
      monthly[months[index]] += cents
    end
  end

  # The part of the trade's total its activities don't claim, laid down by the
  # trade's own spread over its dates.
  def lay_remainder(remainder, monthly, lumps, lump_date)
    trade_spread = spread.presence || "even"
    months = trade_spread == "on_date" ? [] : cash_flow.calendar.months_between(starts_on, finishes_on)
    if months.empty?
      lumps[lump_date || starts_on || cash_flow.data_date || Date.current] += remainder
      return
    end

    weights = trade_spread == "s_curve" ? MoneySplitter.s_curve_weights(months.size) : Array.new(months.size, 1.0)
    MoneySplitter.allocate(remainder, weights).each_with_index do |cents, index|
      monthly[months[index]] += cents
    end
  end

  # One monthly row per month (the table allows one per trade and month), one lump
  # per date.
  def write_relayed_costs(monthly, lumps)
    nonzero_months = monthly.reject { |_month, cents| cents.zero? }
    periods = nonzero_months.any? ? cash_flow.periods_for!(nonzero_months.keys).index_by(&:starts_on) : {}
    nonzero_months.sort.each do |month, cents|
      trade_costs.create!(basis: "monthly", project_period: periods.fetch(month), amount_cents: cents,
                          origin: origin)
    end
    lumps.reject { |_date, cents| cents.zero? }.sort.each do |date, cents|
      trade_costs.create!(basis: "project_total", occurs_on: date, amount_cents: cents, origin: origin)
    end
  end

  def clear_project_summary
    CashFlow.clear_summary_for!(@summary_cash_flow_id || trade_discipline&.cash_flow_id)
  end

  def remember_summary_project
    @summary_cash_flow_id = trade_discipline&.cash_flow_id
  end

  def finish_after_start
    return if starts_on.blank? || finishes_on.blank?
    return if finishes_on >= starts_on

    errors.add(:finishes_on, "must be on or after the start date")
  end
end

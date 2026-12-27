# frozen_string_literal: true

# Shared shape of a costed, dated line under a trade or a variation: a name, a
# positive cost, a start and finish, and how the cost sits in time. The owner (trade
# or variation) decides what the cost is capped by or summed into.
module ActivityLine
  extend ActiveSupport::Concern

  SPREAD_LABELS = {
    "even" => "Evenly across its months",
    "s_curve" => "S-curve — slow start, peak middle, slow finish",
    "on_date" => "One amount on a date"
  }.freeze

  included do
    # The cost as the form typed it ("1,250,000"), kept until the controller parses it.
    attr_accessor :amount

    validates :name, presence: true
    validates :starts_on, :finishes_on, presence: true, unless: :dates_optional?
    validates :spread, inclusion: { in: Trade::SPREADS }
    validate :finish_after_start
    validate :cost_is_an_amount

    scope :dated, -> { where.not(starts_on: nil).where.not(finishes_on: nil) }
  end

  # The date a one-date activity's amount lands on: its own, or the day it starts.
  def occurs_on_date = occurs_on || starts_on

  def spread_label = SPREAD_LABELS[spread] || spread.to_s.humanize

  def window_label
    return "Dates not set" if starts_on.blank? || finishes_on.blank?

    "#{starts_on.strftime('%d %b %y')} → #{finishes_on.strftime('%d %b %y')}"
  end

  # True when this line has enough dates to place its cost in the forecast. Trade
  # activities may be uploaded before their dates are known and filled in later.
  def has_cash_dates?
    return occurs_on_date.present? if spread == "on_date"

    starts_on.present? && finishes_on.present?
  end

  # The positive cents this line places in each month (month-start => cents), by its
  # own shape and dates. An undated line places nothing until its dates are set.
  def monthly_amounts(calendar)
    return {} unless has_cash_dates?

    if spread == "on_date"
      return { occurs_on_date.beginning_of_month => amount_cents.to_i }
    end

    months = calendar.months_between(starts_on, finishes_on)
    return {} if months.empty?

    weights = spread == "s_curve" ? MoneySplitter.s_curve_weights(months.size) : Array.new(months.size, 1.0)
    months.zip(MoneySplitter.allocate(amount_cents.to_i, weights)).to_h
  end

  private

  def dates_optional? = false

  def finish_after_start
    return if starts_on.blank? || finishes_on.blank?
    return if finishes_on >= starts_on

    errors.add(:base, "The activity's finish must be on or after its start date.")
  end

  def cost_is_an_amount
    if amount_cents.nil?
      errors.add(:base, "Enter the activity's cost — a number such as 1,250,000.")
    elsif amount_cents.negative?
      errors.add(:base, "The activity's cost cannot be negative.")
    end
  end
end

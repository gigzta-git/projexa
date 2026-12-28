# frozen_string_literal: true

# An approved addition or variation to the contract: its cost is added to the
# project's forecast cash, spread evenly over the months in its window. Extend PC
# Date also lets the project's completion date move out to the variation's finish
# when that is later; Hold PC Date leaves the completion date where it is.
class ProjectVariation < ApplicationRecord
  EFFECTS = %w[extend_pc hold_pc].freeze
  EFFECT_LABELS = { "extend_pc" => "Extend PC Date", "hold_pc" => "Hold PC Date" }.freeze

  belongs_to :cash_flow
  has_many :variation_activities, inverse_of: :project_variation, dependent: :destroy

  validates :description, presence: true
  validates :amount_cents, presence: true, numericality: { only_integer: true }
  validate :amount_not_zero
  validates :starts_on, :finishes_on, presence: true
  validates :effect, inclusion: { in: EFFECTS }
  validate :finish_after_start

  scope :ordered, -> { order(:starts_on, :finishes_on, :id) }
  scope :extending_pc, -> { where(effect: "extend_pc") }

  after_commit :clear_project_summary
  before_destroy :remember_summary_project

  def project = cash_flow&.project

  def effect_label = EFFECT_LABELS[effect] || effect.to_s.humanize

  def window_label
    "#{starts_on.strftime('%d %b %y')} → #{finishes_on.strftime('%d %b %y')}"
  end

  def has_activities?
    variation_activities.loaded? ? variation_activities.any? : variation_activities.exists?
  end

  # The variation's signed cash by month: its activities' own shapes when it has
  # them, otherwise its amount spread evenly over its window.
  def month_series(calendar)
    if has_activities?
      sign = amount_cents.to_i.negative? ? -1 : 1
      variation_activities.each_with_object(Hash.new(0)) do |activity, series|
        activity.monthly_amounts(calendar).each { |month, cents| series[month] += sign * cents }
      end.reject { |_month, cents| cents.zero? }
    else
      months = calendar.months_between(starts_on, finishes_on)
      return {} if months.empty?

      parts = MoneySplitter.allocate(amount_cents.to_i, Array.new(months.size, 1.0))
      months.zip(parts).to_h.reject { |_month, cents| cents.zero? }
    end
  end

  # Keeps the variation's money and dates in step with its activities: the amount is
  # the sign-kept sum of their costs and the window spans their dates. With no
  # activities left the variation keeps the last total and dates as they were, and
  # spreads that amount evenly over its window again.
  def reapply_activities!
    activities = VariationActivity.where(project_variation_id: id).to_a
    return self if activities.empty?

    sign = amount_cents.to_i.negative? ? -1 : 1
    update!(starts_on: activities.map(&:starts_on).min, finishes_on: activities.map(&:finishes_on).max,
            amount_cents: sign * activities.sum { |activity| activity.amount_cents.to_i })
    self
  end

  private

  def amount_not_zero
    return if has_activities?
    errors.add(:amount_cents, "must be other than 0") if amount_cents.to_i.zero?
  end

  def finish_after_start
    return if starts_on.blank? || finishes_on.blank?
    return if finishes_on >= starts_on

    errors.add(:finishes_on, "must be on or after the start")
  end

  def clear_project_summary
    CashFlow.clear_summary_for!(@summary_cash_flow_id || cash_flow_id)
  end

  def remember_summary_project
    @summary_cash_flow_id = cash_flow_id
  end
end

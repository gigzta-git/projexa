# frozen_string_literal: true

# One line of the programme: a summary row, a task, or a milestone — with the dates
# the schedule gives it. Trades link to activities so their cash dates come from the
# schedule rather than from the money.
class Activity < ApplicationRecord
  belongs_to :project
  has_many :trade_activities, dependent: :destroy
  has_many :trades, through: :trade_activities

  validates :name, presence: true
  validates :source_uid, uniqueness: { scope: :project_id }, allow_blank: true

  scope :ordered, -> { order(:position, :id) }
  scope :work, -> { where(summary: false, milestone: false) }
  scope :dated, -> { where.not(starts_on: nil).where.not(finishes_on: nil) }

  def span = (starts_on && finishes_on) ? "#{starts_on.strftime('%d %b %y')} - #{finishes_on.strftime('%d %b %y')}" : "no dates"

  # The name as the matcher compares it: accents folded ("Façade" -> "facade"), lower
  # case, single spaces, no punctuation.
  def self.normalise(name)
    I18n.transliterate(name.to_s.gsub("&", " and ")).downcase.gsub(/[^a-z0-9 ]+/, " ").squeeze(" ").strip
  end
end

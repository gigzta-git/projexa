# frozen_string_literal: true

# One Main Summary line of a progress claim: a trade or variation row with its
# contract sum, claimed to date, previously approved and this month's claim. Mapped
# to the project trade when the description lines up; an unmatched line is kept for
# review and never changes the forecast.
class ProgressClaimLine < ApplicationRecord
  belongs_to :progress_claim, inverse_of: :lines
  belongs_to :trade, optional: true

  scope :ordered, -> { order(:position, :id) }

  validates :description, presence: true
end

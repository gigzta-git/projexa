# frozen_string_literal: true

# One of the costed, dated activities a variation is broken into. Its cost is
# positive: the variation's own sign decides whether the money is an addition or an
# omission.
class VariationActivity < ApplicationRecord
  include ActivityLine

  belongs_to :project_variation, inverse_of: :variation_activities

  after_save :reapply_to_variation
  after_destroy :reapply_to_variation
  after_commit :clear_project_summary
  before_destroy :remember_summary_project

  private

  def reapply_to_variation
    return if destroyed_by_association.present?

    project_variation.reapply_activities!
  end

  def clear_project_summary
    CashFlow.clear_summary_for!(@summary_cash_flow_id || project_variation&.cash_flow_id)
  end

  def remember_summary_project
    @summary_cash_flow_id = project_variation&.cash_flow_id
  end
end

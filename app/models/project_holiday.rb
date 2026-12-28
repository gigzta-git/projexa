# frozen_string_literal: true

# A non-working day for one project. "+5 days" skips these.
class ProjectHoliday < ApplicationRecord
  belongs_to :cash_flow

  validates :occurs_on, presence: true, uniqueness: { scope: :cash_flow_id }

  after_commit :clear_project_summary

  private

  def project = cash_flow&.project

  def clear_project_summary
    CashFlow.clear_summary_for!(cash_flow_id)
  end
end

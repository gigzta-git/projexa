# frozen_string_literal: true

# A non-working day for one project. "+5 days" skips these.
class ProjectHoliday < ApplicationRecord
  belongs_to :project

  validates :occurs_on, presence: true, uniqueness: { scope: :project_id }

  after_commit :clear_project_summary

  private

  def clear_project_summary
    Project.clear_summary_for!(project_id)
  end
end

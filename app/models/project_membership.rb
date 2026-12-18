# frozen_string_literal: true

# One member's or client's access to one project, granted by an organization admin
# from that person's page. Admins can open every project in their organization
# already, so a membership is only ever created for a member or a client.
class ProjectMembership < ApplicationRecord
  belongs_to :project
  belongs_to :user

  validates :project_id, uniqueness: { scope: :user_id }
  validate :member_of_the_projects_organization

  after_destroy :remove_cash_flow_shares

  # Makes this person's grants exactly the projects given (ids already scoped to
  # the organization). Admins open every project, so they carry no grants; a project
  # taken away cannot stay the person's remembered landing.
  def self.sync_access!(user:, project_ids:)
    ids = Array(project_ids).map(&:to_i).uniq
    ids = [] unless user.member_or_client?

    transaction do
      if ids.empty?
        user.project_memberships.destroy_all
      else
        user.project_memberships.where.not(project_id: ids).destroy_all
        (ids - user.project_memberships.pluck(:project_id)).each do |project_id|
          user.project_memberships.create!(project_id: project_id)
        end
      end

      user.update_column(:last_project_id, nil) if user.last_project_id.present? && !ids.include?(user.last_project_id)
    end
  end

  private

  def remove_cash_flow_shares
    CashFlowShare.joins(:cash_flow)
                 .where(user_id: user_id, cash_flows: { project_id: project_id })
                 .delete_all
  end

  def member_of_the_projects_organization
    return if project.blank? || user.blank?
    return if user.member_or_client? && user.organization_id == project.organization_id

    errors.add(:user, "must be a member of the project's organization")
  end
end

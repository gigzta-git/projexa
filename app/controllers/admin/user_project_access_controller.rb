# frozen_string_literal: true

module Admin
  # Which projects a member or client may open, set from their own admin page. Only an
  # organization's admin manages this: an admin can open every project already and
  # the platform super admin has no organization.
  class UserProjectAccessController < BaseController
    before_action :require_company_admin

    def update
      user = current_organization.users.find(params[:id])

      unless user.member_or_client?
        return redirect_to admin_user_path(user),
                           alert: "Project access is for member and client users — an admin can open every project already."
      end

      # Only this organization's projects can be shared, whatever ids were posted.
      ids = current_organization.projects.where(id: Array(params[:project_ids]).reject(&:blank?)).pluck(:id)

      ProjectMembership.sync_access!(user: user, project_ids: ids)

      audit!(user, :updated)
      redirect_to admin_user_path(user), notice: "Project access updated for #{user.username}."
    end
  end
end

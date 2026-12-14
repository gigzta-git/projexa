# frozen_string_literal: true

module Admin
  class BaseController < ApplicationController
    include RecordsAudit
    before_action :require_staff
    layout "admin"
    after_action :remember_last_project

    private

    # Any page inside a project — its own page, a discipline, a trade, an import or a
    # delay — makes that project the one sign-in and "/" take this person back to.
    # The project-scoped controllers all assign @project; anywhere else there is
    # nothing to remember.
    def remember_last_project
      project = @project if defined?(@project)
      return unless project&.persisted? && Current.user
      return unless project.organization_id == Current.user.organization_id
      return if Current.user.last_project_id == project.id

      Current.user.update_column(:last_project_id, project.id)
    end

    # Both an organization's admin and the platform super_admin can reach the admin area.
    def require_staff
      return if Current.user&.staff?

      redirect_to root_path, alert: "You are not authorized to access the admin area."
    end

    # Only the platform super_admin.
    def require_super_admin
      return if Current.user&.super_admin?

      redirect_to admin_root_path, alert: "Only the platform super admin can do that."
    end

    # Only an organization's admin — not the platform super_admin.
    def require_company_admin
      return if Current.user&.admin?

      redirect_to admin_root_path, alert: "That area is for organization admins."
    end

    # The organization whose data the current staff member may manage.
    # Organization admins are locked to their own organization. The super_admin is
    # not tied to one, so controllers that need an org for a super_admin should
    # resolve it explicitly (e.g. from params).
    def current_organization
      Current.user&.organization
    end
    helper_method :current_organization

    # Scope a relation to the current admin's organization. Super admins see
    # everything; organization admins see only their organization's rows.
    def scope_to_organization(relation)
      return relation if Current.user&.super_admin?

      relation.where(organization_id: Current.user&.organization_id)
    end
  end
end

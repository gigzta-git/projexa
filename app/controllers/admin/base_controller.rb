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

    # Projects and the trade disciplines beneath them are open to an organization's
    # admins and to the members and clients an admin has shared a project with. Every
    # other admin screen stays staff-only.
    def require_project_member_or_staff
      return if Current.user&.staff?
      return if Current.user&.member_or_client? && Current.user.organization_id.present?

      redirect_to root_path, alert: "You are not authorized to access the admin area."
    end

    # Clients see the projects shared with them read-only: every page inside one is
    # open to them, but nothing they press there may change the project (uploading and
    # confirming payment certificates is the one write they are allowed).
    def require_project_editor
      return unless Current.user&.client?

      target = defined?(@project) && @project&.persisted? ? project_path(@project) : projects_path
      redirect_to target, alert: "Clients have read-only access to projects — that change is not allowed."
    end

    # The projects this person may open — every organization project for an admin,
    # the shared ones for a member. The project-scoped controllers look projects up
    # through this, so an unshared project is simply not found.
    def accessible_projects
      Current.user ? Current.user.accessible_projects : Project.none
    end

    helper_method :project_home_path, :current_cash_flow, :visible_cash_flows

    # Remember the cash flow a person is working inside, so detail pages and the
    # actions they trigger come back to that cash flow's view.
    def remember_cash_flow(cash_flow)
      return unless cash_flow&.persisted?

      session[:cash_flow_id] = cash_flow.id
      Current.cash_flow = cash_flow
    end

    # Pick the cash flow this project-scoped request works inside: the explicit
    # cash flow route id, else the remembered one, else the first visible one.
    def set_current_cash_flow
      Current.cash_flow = nil
      return unless Current.user && params[:project_id].present?

      project = accessible_projects.find_by(id: params[:project_id])
      return unless project

      explicit_id = params[:controller] == "admin/cash_flows" ? params[:id] : nil
      flow_id = explicit_id.presence || session[:cash_flow_id]
      flow = visible_cash_flows(project).find_by(id: flow_id) if flow_id.present?
      flow ||= visible_cash_flows(project).ordered.first
      Current.cash_flow = flow
    end

    # The remembered cash flow, scoped to the project of the current page.
    def remembered_cash_flow
      return Current.cash_flow if Current.cash_flow && Current.cash_flow.project_id == @project&.id
      return @remembered_cash_flow if defined?(@remembered_cash_flow)

      id = session[:cash_flow_id]
      @remembered_cash_flow = @project && id ? visible_cash_flows.find_by(id: id) : nil
    end

    def visible_cash_flows(project = @project)
      return CashFlow.none unless project

      project.cash_flows.visible_to(Current.user)
    end

    def current_cash_flow
      return @cash_flow if defined?(@cash_flow) && @cash_flow&.persisted?

      remembered_cash_flow || visible_cash_flows.ordered.first
    end

    # Where "back to the project" goes: the open cash flow's view when there is one
    # remembered, otherwise the project's cash flow list.
    def project_home_path(open: nil, anchor: nil)
      cash_flow = remembered_cash_flow
      extra = {}
      extra[:open] = open if open
      extra[:anchor] = anchor if anchor
      if cash_flow
        project_cash_flow_path(@project, cash_flow, **extra)
      else
        project_path(@project, **extra)
      end
    end

    # The Summary grid's cell display: Amounts or Percentage. ?cells=amount|percent
    # sets it (and remembers it for the session); no param keeps the session choice.
    def summary_percent_view?
      mode = params[:cells].to_s
      if %w[amount percent].include?(mode)
        session[:summary_cells] = mode
        mode == "percent"
      else
        session[:summary_cells] == "percent"
      end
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

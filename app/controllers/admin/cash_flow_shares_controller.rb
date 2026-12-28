# frozen_string_literal: true

module Admin
  # Sharing one cash flow with the people who already have access to its project.
  # Only the flow's owner or an organization admin may change who it is shared with.
  class CashFlowSharesController < BaseController
    skip_before_action :require_staff
    before_action :require_organization
    before_action :require_project_member_or_staff
    before_action :set_project
    before_action :set_cash_flow
    before_action :require_share_manager

    def show
      @shareable_users = @cash_flow.shareable_users.to_a
      @shared_user_ids = @cash_flow.cash_flow_shares.pluck(:user_id).to_set
    end

    def update
      allowed_ids = @cash_flow.shareable_users.pluck(:id)
      user_ids = Array(params[:user_ids]).map(&:to_i).uniq.select { |id| allowed_ids.include?(id) }

      CashFlowShare.transaction do
        @cash_flow.cash_flow_shares.where.not(user_id: user_ids).destroy_all
        existing = @cash_flow.cash_flow_shares.pluck(:user_id)
        (user_ids - existing).each { |user_id| @cash_flow.cash_flow_shares.create!(user_id: user_id) }
      end

      metadata = { "shared_with" => user_ids, "owner_id" => @cash_flow.owner_id }
      if Current.user&.staff? && @cash_flow.owner_id != Current.user.id
        metadata["admin_override"] = true
        metadata["owner_username"] = @cash_flow.owner&.username
      end
      audit!(@cash_flow, :updated, metadata: metadata)
      redirect_to projects_path(open: @project.id), notice: "Sharing for '#{@cash_flow.name}' updated."
    end

    private

    def require_organization
      return if current_organization

      redirect_to admin_root_path, alert: "Projects belong to an organization."
    end

    def set_project
      @project = accessible_projects.find(params[:project_id])
    end

    def set_cash_flow
      @cash_flow = visible_cash_flows.find(params[:id])
    end

    def require_share_manager
      return if @cash_flow.shareable_by?(Current.user)

      redirect_to project_cash_flow_path(@project, @cash_flow),
                  alert: "Only the cash flow's owner or an admin can share it."
    end
  end
end

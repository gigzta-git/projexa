# frozen_string_literal: true

module Admin
  class DashboardController < BaseController
    # Admin landing: the dashboard, for organization admins and the super_admin alike.
    def root
      redirect_to admin_dashboard_path
    end

    def index
      users = scope_to_organization(User.all)

      @total_users = users.count
      @admin_count = users.where(role: :admin).count
      # Invited, never accepted: the people an admin is waiting on.
      @pending_count = users.where.not(invited_at: nil).where(password_digest: nil).count
      @recent_users = users.includes(avatar_attachment: :blob).order(created_at: :desc).limit(6)
      @recent_activity = AuditEvent.where(user_id: users.select(:id))
                                   .newest_first
                                   .includes(:user, :auditable)
                                   .limit(6)

      return unless Current.user.super_admin?

      @organization_count = Organization.count
      @recent_organizations = Organization.order(created_at: :desc).limit(6)
    end
  end
end

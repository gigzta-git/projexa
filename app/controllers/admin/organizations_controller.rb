# frozen_string_literal: true

module Admin
  # Platform tenants, read-only for the super admin. Organizations are created
  # through sign-up, and each organization's admin manages its own users.
  class OrganizationsController < BaseController
    include Paginatable

    before_action :require_super_admin
    before_action :set_organization, only: :show

    def index
      @pagy, @organizations = pagy(Organization.order(:name))
    end

    def show
      @admins = @organization.users.where(role: :admin).order(:username)
      @member_count = @organization.users.count
      @pending_count = @organization.users.where.not(invited_at: nil).where(password_digest: nil).count
    end

    private

    def set_organization
      @organization = Organization.find(params[:id])
    end
  end
end

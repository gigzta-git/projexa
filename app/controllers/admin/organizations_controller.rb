# frozen_string_literal: true

module Admin
  # Platform tenants, for the super admin only. Organizations are created either
  # by sign-up or here; each organization's admin then manages its own people.
  #
  # Creating one also provisions its first admin as an *invited* account: no
  # password is chosen for them, and the invitation email carries the only link
  # that sets one — the same flow as inviting a teammate.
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

    def new
      @organization = Organization.new(time_zone: Organization::DEFAULT_TIME_ZONE)
      @admin = User.new(role: :admin)
    end

    def create
      @organization = Organization.new(organization_params)
      @admin = User.new(admin_params.merge(role: :admin, invited_at: Time.current))

      # The invitation is the account's only way in, so creating it without being
      # able to send the link would leave a customer with nothing. Say so instead.
      unless Projexa::MailSettings.configured?
        @organization.valid?
        @admin.valid?
        flash.now[:alert] = "The organization wasn't created: email isn't set up for this " \
                            "installation, so the first admin's invitation can't be sent. " \
                            "Add SMTP_USER and SMTP_PASSWORD, then try again."
        return render :new, status: :unprocessable_entity
      end

      Organization.transaction do
        @organization.save!
        @admin.organization = @organization
        @admin.save!
      end

      AuditEvent.record!(auditable: @organization, kind: :created)
      AuditEvent.record!(auditable: @admin, kind: :created)
      InvitationMailer.invite(@admin, invited_by: Current.user).deliver_later

      redirect_to admin_organization_path(@organization),
                  notice: "Organization '#{@organization.name}' created — invitation sent to #{@admin.email}."
    rescue ActiveRecord::RecordInvalid
      render :new, status: :unprocessable_entity
    end

    private

    def set_organization
      @organization = Organization.find(params[:id])
    end

    def organization_params
      params.require(:organization).permit(:name, :time_zone, :logo, :remove_logo)
    end

    def admin_params
      params.require(:user).permit(:username, :email)
    end
  end
end

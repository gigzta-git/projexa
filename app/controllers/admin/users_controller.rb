# frozen_string_literal: true

module Admin
  # User management. Organization admins manage people within their own
  # organization. The super_admin manages users across all organizations and must
  # assign each user to a specific organization via the form.
  class UsersController < BaseController
    include Paginatable

    before_action :set_user, only: %i[show edit update destroy toggle_role set_password resend_invitation]
    before_action :load_project_options, only: %i[show new create edit update]

    # Roles an administrator may hand out. `super_admin` is seed-only and capped at
    # one by the model, so it can never be assigned from this screen.
    ASSIGNABLE_ROLES = %w[admin member client].freeze

    def index
      # avatar_attachment/blob are read by user_avatar_tag for every row.
      @users = scope_to_organization(User.all).includes(avatar_attachment: :blob).order(created_at: :desc)

      if params[:query].present?
        q = "%#{params[:query].downcase.strip}%"
        @users = @users.where("lower(username) LIKE ? OR lower(email) LIKE ?", q, q)
      end

      if params[:role].present?
        if params[:role] == "pending"
          # Invited, never accepted: the people an admin is waiting on.
          @users = @users.where.not(invited_at: nil).where(password_digest: nil)
        elsif User.roles.key?(params[:role])
          @users = @users.where(role: params[:role])
        end
      end

      base = scope_to_organization(User.all)
      @total_count = base.count
      @admin_count = base.where(role: :admin).count
      @pending_count = base.where.not(invited_at: nil).where(password_digest: nil).count

      @pagy, @users = pagy(@users)
      @project_counts = ProjectMembership.where(user_id: @users.map(&:id)).group(:user_id).count
    end

    def show
      @sessions = @user.sessions.order(created_at: :desc).limit(10)
    end

    def new
      @user = User.new(role: :member, organization: default_organization)
    end

    def create
      @user = User.new(user_params)
      @user.changed_by_administrator = true
      @user.organization = assigned_organization
      @user.role = requested_role

      if @user.save
        sync_project_access(@user)
        audit!(@user, :created)
        redirect_to admin_users_path, notice: "User '#{@user.username}' was successfully created."
      else
        render :new, status: :unprocessable_entity
      end
    end

    def edit
    end

    def update
      # An administrator editing someone else can't know their current password;
      # the model's self-service challenge rule steps aside for this request.
      @user.changed_by_administrator = true
      @user.assign_attributes(user_params)
      @user.organization = assigned_organization if assign_organization?
      # The super_admin's own role is never changed through this form.
      @user.role = requested_role unless @user.super_admin?

      if @user.save
        sync_project_access(@user)
        audit!(@user, :updated)
        redirect_to admin_user_path(@user), notice: "User '#{@user.username}' was successfully updated."
      else
        render :edit, status: :unprocessable_entity
      end
    end

    def destroy
      if @user == Current.user
        redirect_to admin_users_path, alert: "You cannot delete your own account."
        return
      end

      if @user.super_admin?
        redirect_to admin_users_path, alert: "The super admin account cannot be deleted."
        return
      end

      username = @user.username
      audit!(@user, :deleted)
      @user.destroy
      redirect_to admin_users_path, notice: "User '#{username}' has been deleted."
    end

    # Someone with no email address cannot use the emailed password link; an
    # administrator chooses a password for them here. Users with an email keep the
    # emailed reset flow (or Edit user).
    def set_password
      unless @user.email.blank?
        return redirect_to admin_user_path(@user),
                           alert: "This user has an email address — they can reset their password by email, " \
                                  "or you can change it from Edit user."
      end

      @user.changed_by_administrator = true
      if params.dig(:user, :password).blank?
        @user.errors.add(:password, "is required — choose a password for #{@user.username}")
        return render_show_with_password_error
      end

      if @user.update(set_password_params)
        audit!(@user, :updated)
        redirect_to admin_user_path(@user),
                    notice: "Password set for '#{@user.username}' — they can sign in with it now."
      else
        render_show_with_password_error
      end
    end

    # Quick toggle between an organization's admin and an ordinary member.
    def toggle_role
      if @user == Current.user
        redirect_to admin_users_path, alert: "You cannot change your own role."
        return
      end

      if @user.super_admin?
        redirect_to admin_users_path, alert: "The super admin role cannot be changed."
        return
      end

      new_role = @user.admin? ? :member : :admin
      @user.update!(role: new_role)
      audit!(@user, :updated)
      redirect_back fallback_location: admin_users_path, notice: "Role #{new_role} granted for '#{@user.username}'."
    end

    # Send the invitation again to someone who hasn't accepted yet.
    def resend_invitation
      unless @user.invited?
        return redirect_to admin_users_path, alert: "#{@user.username} has already accepted their invitation."
      end

      unless Projexa::MailSettings.configured?
        return redirect_to admin_users_path,
                           alert: "Invitations can't be sent yet — email isn't set up for this installation."
      end

      @user.send_invitation!(invited_by: Current.user)
      redirect_to admin_users_path, notice: "Invitation re-sent to #{@user.email}."
    end

    private

    def set_password_params
      params.require(:user).permit(:password, :password_confirmation)
    end

    def render_show_with_password_error
      @sessions = @user.sessions.order(created_at: :desc).limit(10)
      render :show, status: :unprocessable_entity
    end

    # The project checkboxes on the user form (and the panel on the user page):
    # only an organization admin assigns projects, and only its own projects exist
    # to give.
    def load_project_options
      return unless Current.user.admin? && current_organization

      @projects = current_organization.projects.order(:name).to_a
      @shared_project_ids = (@user&.project_memberships&.pluck(:project_id) || []).to_set
    end

    # Applies the ticked projects from the user form. A form that didn't carry the
    # field at all (a partial update, a test) leaves existing access alone.
    def sync_project_access(user)
      posted = params.dig(:user, :project_ids)
      return if posted.nil? || Current.user.super_admin? || current_organization.nil?

      ids = current_organization.projects.where(id: Array(posted).reject(&:blank?)).pluck(:id)
      ProjectMembership.sync_access!(user: user, project_ids: ids)
    end

    def set_user
      @user = scope_to_organization(User.all).find(params[:id])
    end

    # Organization admins may only assign users to their own organization. The
    # super_admin picks the organization explicitly on the form.
    def assigned_organization
      if Current.user.super_admin?
        Organization.find_by(id: params.dig(:user, :organization_id))
      else
        Current.user.organization
      end
    end

    # Never reassign the super_admin's own (nil) organization.
    def assign_organization?
      Current.user.super_admin? || !@user.super_admin?
    end

    def default_organization
      Current.user.super_admin? ? nil : Current.user.organization
    end

    # Only the assignable roles come through the form; anything else (including
    # super_admin) falls back to member rather than escalating.
    def requested_role
      requested = params.dig(:user, :role).to_s
      ASSIGNABLE_ROLES.include?(requested) ? requested : "member"
    end

    # Note: `role` and `organization_id` are deliberately NOT mass-assigned here.
    # They are set explicitly and safely in create/update (see requested_role and
    # assigned_organization) to prevent privilege escalation or assigning a user to
    # another organization.
    def user_params
      permitted = %i[username email avatar remove_avatar]
      permitted += %i[password password_confirmation] if params.dig(:user, :password).present?
      ignored = %i[role organization_id]
      ignored += %i[password password_confirmation] unless permitted.include?(:password)
      params.require(:user).except(*ignored).permit(*permitted)
    end
  end
end

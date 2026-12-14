class UsersController < ApplicationController
  before_action :set_user, only: [ :edit, :update, :profile ]

  def edit
    @scope = "account"
  end

  def profile
    @scope = "profile"
  end

  def update
    if @user.update(user_params)
      redirect_to safe_redirect_path, notice: "Your account has been updated."
    else
      @scope = params[:redirect_to]&.include?("profile") ? "profile" : "account"
      render @scope == "profile" ? :profile : :edit, status: :unprocessable_entity
    end
  end

  private

  # The post-update destination comes from the query string, so it must be a
  # local path — never an absolute URL or a protocol-relative //host.
  def safe_redirect_path
    candidate = params[:redirect_to].to_s
    return candidate if candidate.start_with?("/") && !candidate.start_with?("//", "/\\")

    edit_user_path
  end

  def user_params
    params.require(:user).permit(:username, :avatar, :remove_avatar)
  end

  def set_user
    @user = Current.user
  end
end

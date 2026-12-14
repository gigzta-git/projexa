# frozen_string_literal: true

# The other half of an invitation: the invited person sets their first password.
# The token is the proof of possession, so no current password is asked for.
class InvitationsController < ApplicationController
  skip_before_action :authenticate
  before_action :set_noindex
  before_action :set_user

  def edit
  end

  def update
    if @user.accept_invitation!(password_params)
      start_session(@user)
      redirect_to after_sign_in_path_for(root_path),
                  notice: "Welcome to #{@user.organization.name} — your account is ready."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private

  def set_user
    @user = User.find_by_token_for!(:invitation, params[:token])
    @user = nil unless @user.invited?
    return if @user

    redirect_to sign_in_path, alert: "That invitation has expired or was already used."
  rescue StandardError
    redirect_to sign_in_path, alert: "That invitation has expired or was already used."
  end

  def password_params
    params.require(:user).permit(:password, :password_confirmation)
  end
end

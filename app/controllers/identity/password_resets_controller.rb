# Resetting a password sends mail and hashes a password; both are worth throttling.
class Identity::PasswordResetsController < ApplicationController
  skip_before_action :authenticate
  before_action :set_noindex

  before_action :set_user, only: %i[ edit update ]
  rate_limit to: 10, within: 1.hour, only: :create,
             by: -> { request.remote_ip },
             with: -> { redirect_to new_identity_password_reset_path, alert: "That's a few reset requests — try again later." }

  def new
  end

  def edit
  end

  def create
    email = params[:email].to_s.strip.downcase

    if email.present? && (@user = User.find_by(email: email))
      send_password_reset_email
    end

    # Always respond the same way so the form can't be used to probe which
    # emails have accounts. Users with no email on file must ask their admin.
    redirect_to sign_in_path, notice: "If an account with that email exists, we've sent reset instructions."
  end

  def update
    if user_params[:password] == user_params[:password_confirmation]
      # A reset link proves control of the email address, so the current
      # password is not required here.
      @user.via_password_reset = true
      if @user.update(user_params)
        redirect_to sign_in_path, notice: "Your password was reset successfully. Please sign in"
      else
        render :edit, status: :unprocessable_entity
      end
    else
      redirect_to edit_identity_password_reset_path(sid: params[:sid]), notice: "Your passwords do not match. Please try again."
    end
  end

  private

  def set_user
    @user = User.find_by_token_for!(:password_reset, params[:sid])
  rescue StandardError
    redirect_to new_identity_password_reset_path, alert: "That password reset link is invalid"
  end

  def user_params
    params.permit(:password, :password_confirmation)
  end

  def send_password_reset_email
    UserMailer.with(user: @user).password_reset.deliver_later
  end
end

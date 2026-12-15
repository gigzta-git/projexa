# frozen_string_literal: true

# The signed-in password screens. Staff change their own password here with the
# current one; members and clients never do — they ask for an emailed link instead,
# and give an email address first when their account has none.
class PasswordsController < ApplicationController
  before_action :set_noindex
  before_action :set_user
  before_action :require_staff_password_change, only: %i[ edit update ]

  rate_limit to: 10, within: 1.hour, only: :link,
             by: -> { Current.user&.id || request.remote_ip },
             with: -> { redirect_to edit_user_path, alert: "That's a few link requests — try again later." }

  def edit
  end

  def update
    if @user.update(user_params)
      redirect_to root_path, notice: "Your password has been changed"
    else
      render :edit, status: :unprocessable_entity
    end
  end

  # Email the member a password-reset link. If the member has no email yet, the
  # address they give is saved to their account and the link goes there — the
  # password itself changes only when the link is opened.
  def link
    user = @user

    unless user.member_or_client?
      return redirect_to edit_user_path, alert: "An admin can change their password on the Change password page."
    end

    if user.email.blank?
      email = params[:email].to_s.strip
      if email.blank?
        return redirect_to edit_user_path, alert: "Enter an email address so we can send you a password link."
      end

      user.adding_email_for_password_link = true
      unless user.update(email: email)
        return redirect_to edit_user_path,
                           alert: "That email could not be used: #{user.errors.full_messages.to_sentence}."
      end
    end

    UserMailer.with(user: user).password_reset.deliver_later
    redirect_to edit_user_path, notice: "We've emailed a password link to #{user.email}."
  end

  private
    def set_user
      @user = Current.user
    end

    # Members and clients set a new password from the emailed link only.
    def require_staff_password_change
      return unless Current.user.member_or_client?

      redirect_to edit_user_path,
                  alert: "Members and clients change their password from an emailed link — use “Email me a link” on My account."
    end

    def user_params
      params.permit(:password, :password_confirmation, :password_challenge).with_defaults(password_challenge: "")
    end
end

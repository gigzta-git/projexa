# frozen_string_literal: true

# Proving a self-serve sign-up's address. The link is signed and expires with the
# request that started it, so a leaked or replayed token cannot verify a different
# address.
class EmailVerificationsController < ApplicationController
  skip_before_action :authenticate, only: :show

  def show
    user = User.find_by_token_for(:email_verification, params[:token])
    if user.nil?
      return redirect_to root_path, alert: "That confirmation link has expired. Sign in and ask for a new one."
    end

    user.verify_email!
    redirect_to(user == Current.user ? admin_root_path : sign_in_path,
                notice: user == Current.user ? "Email confirmed — you're all set." : "Email confirmed. Sign in to continue.")
  end

  # Resend, from the banner or the sign-in screen.
  def create
    user = Current.user
    return redirect_to sign_in_path if user.nil?

    if user.email_verification_pending?
      UserMailer.with(user: user).email_verification.deliver_now
      redirect_back fallback_location: admin_root_path, notice: "Confirmation sent to #{user.email}."
    else
      redirect_back fallback_location: admin_root_path, notice: "Your email is already confirmed."
    end
  rescue StandardError => e
    Rails.logger.error "Verification email failed for user #{user&.id}: #{e.class}: #{e.message}"
    redirect_back fallback_location: admin_root_path, alert: "We couldn't send that just now — try again shortly."
  end
end

# frozen_string_literal: true

# Second step of sign-in: a TOTP code (or a recovery code) for users with 2FA
# enabled, or first-time authenticator setup for super admins and teams whose
# organization requires it. Signed-in users can also opt in from their account.
class TwoFactorController < ApplicationController
  skip_before_action :authenticate, only: %i[show setup enable verify]
  skip_before_action :store_location, only: %i[show setup enable verify]
  before_action :set_pending_user, only: %i[show setup enable verify]

  rate_limit to: 20, within: 15.minutes, only: %i[enable verify],
             by: -> { request.remote_ip },
             name: "two-factor-login",
             with: -> { redirect_to two_factor_path, alert: "Too many attempts — wait a few minutes and try again." }

  rate_limit to: 20, within: 15.minutes, only: :account_enable,
             by: -> { request.remote_ip },
             name: "two-factor-account",
             with: -> { redirect_to edit_user_path, alert: "Too many attempts — wait a few minutes and try again." }

  def show
    return redirect_to(two_factor_setup_path) unless @user.two_factor_enabled?

    render :show
  end

  def setup
    return redirect_to(two_factor_path) if @user.two_factor_enabled?

    prepare_setup(two_factor_setup_path)
    render :setup
  end

  def enable
    return redirect_to(two_factor_path) if @user.two_factor_enabled?

    if @user.verify_otp_code(params[:code])
      codes = @user.enable_two_factor!
      clear_pending
      sign_in_user!(@user)
      session[:two_factor_recovery_codes] = codes
      redirect_to two_factor_recovery_codes_path, notice: "Two-factor authentication enabled."
    else
      prepare_setup(two_factor_setup_path)
      @error = "That code didn't match — check the code in your authenticator app and try again."
      render :setup, status: :unprocessable_entity
    end
  end

  # Signed-in users can opt in without going through the sign-in challenge.
  def account_setup
    return redirect_to edit_user_path, notice: "Two-factor authentication is already enabled." if Current.user.two_factor_enabled?

    @user = Current.user
    prepare_setup(account_two_factor_setup_path)
    render :setup
  end

  def account_enable
    @user = Current.user
    return redirect_to edit_user_path if @user.two_factor_enabled?

    if @user.verify_otp_code(params[:code])
      codes = @user.enable_two_factor!
      session[:two_factor_recovery_codes] = codes
      redirect_to two_factor_recovery_codes_path, notice: "Two-factor authentication enabled."
    else
      prepare_setup(account_two_factor_setup_path)
      @error = "That code didn't match — check the code in your authenticator app and try again."
      render :setup, status: :unprocessable_entity
    end
  end

  def verify
    return redirect_to(two_factor_setup_path) unless @user.two_factor_enabled?

    if @user.verify_second_factor(params[:code])
      clear_pending
      sign_in_user!(@user)
      redirect_to after_sign_in_path_for(root_path, user: @user), notice: "Signed in successfully."
    else
      @error = "That code didn't match — try the latest code from your authenticator app or a recovery code."
      render :show, status: :unprocessable_entity
    end
  end

  def recovery_codes
    @recovery_codes = session.delete(:two_factor_recovery_codes)
    return redirect_to(root_path, alert: "Recovery codes are only shown once after setup.") unless @recovery_codes

    @continue_path = after_sign_in_path_for(root_path, user: Current.user)
    render :recovery_codes
  end

  private

  def set_pending_user
    @user = User.find_by(id: session[:two_factor_user_id])
    started_at = session[:two_factor_started_at].to_i
    return if @user && started_at.positive? && Time.current.to_i - started_at <= 15.minutes.to_i

    clear_pending
    redirect_to sign_in_path, alert: "Please sign in to continue."
  end

  def prepare_setup(form_url)
    @form_url = form_url
    @secret = @user.ensure_two_factor_secret!
    @qr_svg = RQRCode::QRCode.new(@user.two_factor_provisioning_uri).as_svg(
      module_size: 4, use_path: true, viewbox: true, color: "14263d", shape_rendering: "crispEdges"
    )
  end

  def clear_pending
    session.delete(:two_factor_user_id)
    session.delete(:two_factor_started_at)
  end
end

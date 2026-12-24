# frozen_string_literal: true

# Self-serve account creation: one form makes the organization and its first
# admin, then signs them in.
class SignUpsController < ApplicationController
  skip_before_action :authenticate
  skip_before_action :store_location
  before_action :redirect_if_signed_in, only: %i[new create]
  # Creating an account hashes a password (deliberately slow) and writes a tenant:
  # the most expensive public request there is. Ten an hour per address is plenty.
  rate_limit to: 10, within: 1.hour, only: :create,
             by: -> { request.remote_ip },
             with: -> { redirect_to sign_up_path, alert: "That's a few accounts from here — try again later." }
  before_action :set_noindex, only: %i[new]

  def new
    @organization_name = ""
    @user = User.new
  end

  def create
    organization = Organization.new(name: params.dig(:sign_up, :organization_name))
    @user = User.new(
      username: params.dig(:sign_up, :username),
      email: params.dig(:sign_up, :email),
      password: params.dig(:sign_up, :password),
      password_confirmation: params.dig(:sign_up, :password_confirmation),
      role: :admin
    )

    Organization.transaction do
      organization.save!
      @user.organization = organization
      @user.email_verification_required_at = Time.current
      @user.save!
      start_session(@user)
    end

    begin
      UserMailer.with(user: @user).email_verification.deliver_now
    rescue StandardError => e
      Rails.logger.error "Verification email failed on sign-up for user #{@user.id}: #{e.class}: #{e.message}"
    end

    redirect_to after_sign_in_path_for(root_path),
                notice: "Welcome to CashPlaner — check your email to confirm your address."
  rescue ActiveRecord::RecordInvalid
    @organization_name = params.dig(:sign_up, :organization_name)
    organization&.errors&.each { |error| @user.errors.add(:base, "Organization #{error.full_message.downcase}") }
    render :new, status: :unprocessable_entity
  end

  private

  def redirect_if_signed_in
    redirect_to root_path if Current.user
  end

  def set_noindex
    response.set_header("X-Robots-Tag", "noindex, nofollow")
  end
end

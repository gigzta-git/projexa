# frozen_string_literal: true

# Public early-access interest submissions from the landing page. Leads are stored
# in the database and, when mail is configured, emailed to the CashPlaner inbox.
class InterestsController < ApplicationController
  skip_before_action :authenticate, only: :create
  skip_before_action :store_location, only: :create
  rate_limit to: 5, within: 1.hour, only: :create,
             by: -> { request.remote_ip },
             with: -> { redirect_to root_path(anchor: "interest"), alert: "That's a few requests from here — try again later." }

  def create
    if params[:website].present?
      return redirect_to root_path(anchor: "interest"), notice: "Thanks — we'll be in touch soon."
    end

    unless Projexa::Altcha.verified?(params[:altcha])
      interest = build_interest
      interest.errors.add(:base, "Please complete the verification challenge and try again.")
      @interest = interest
      return render "home/index", status: :unprocessable_entity
    end

    interest = build_interest
    if interest.save
      notify_interest(interest)
      redirect_to root_path(anchor: "interest"), notice: "Thanks — your interest has been sent. We'll be in touch soon."
    else
      @interest = interest
      render "home/index", status: :unprocessable_entity
    end
  end

  private

  def build_interest
    # The role is just the visitor's job title, not an account privilege; assign
    # it explicitly rather than mass-assigning a key Brakeman treats as sensitive.
    Interest.new(interest_params).tap { |interest| interest.role = params.dig(:interest, :role).to_s }
  end

  def interest_params
    params.require(:interest).permit(:name, :email, :organization, :message)
  end

  def notify_interest(interest)
    InterestMailer.notify(interest).deliver_now
  rescue StandardError => e
    Rails.logger.error "Interest notification failed for interest #{interest.id}: #{e.class}: #{e.message}"
  end
end

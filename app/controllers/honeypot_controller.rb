class HoneypotController < ApplicationController
  skip_before_action :authenticate, raise: false

  def trap
    # Don't ban admins
    return head :ok if Current.user&.admin?

    # Ban the scraper's IP for 24 hours
    Rails.cache.write("banned_ip_#{request.ip}", true, expires_in: 24.hours)

    # Log the ban for admin review
    Rails.logger.warn "IP BANNED BY HONEYPOT: #{request.ip} - Agent: #{request.user_agent}"

    # Respond with a generic empty response so it thinks it crawled successfully
    head :ok
  end
end

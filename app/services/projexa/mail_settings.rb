# frozen_string_literal: true

# One place that knows whether email can actually leave the app. Dev writes to
# tmp/mails when nothing is configured, so without this the first an admin hears
# of it is a password reset that never arrives.
module Projexa::MailSettings
  # Raised when a mailer runs without SMTP credentials outside development.
  class NotConfigured < StandardError; end

  REQUIRED = %w[SMTP_USER SMTP_PASSWORD].freeze
  RECOMMENDED = %w[MAIL_FROM MAIL_DOMAIN].freeze

  module_function

  def missing = REQUIRED.reject { |key| ENV[key].to_s.strip.present? }

  def configured? = missing.empty?

  # The From header, display name included. A bare address shows up in an inbox as
  # "admin" — the local part — so the name is what makes it read as the product.
  def from_header
    raw = ENV.fetch("MAIL_FROM", "no-reply@example.com").to_s.strip
    return raw if raw.include?("<") # already "Name <address>"

    name = ENV["MAIL_FROM_NAME"].to_s.strip.presence || "CashPlaner"
    "#{name} <#{raw}>"
  end

  # Where mail actually goes right now, in words an admin can act on.
  def delivery_note
    return "Messages are sent through Brevo." if configured?

    if Rails.env.local?
      "Messages are written to tmp/mails instead of being sent."
    else
      "Invitations and password resets can't be sent."
    end
  end

  # Which keys to set, for the banner and the rake task.
  def checklist
    REQUIRED.map { |key| [ key, ENV[key].present? ] } +
      RECOMMENDED.map { |key| [ key, ENV[key].present? ] }
  end
end

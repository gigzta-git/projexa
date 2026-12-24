# frozen_string_literal: true

# Where an unhandled exception goes in production: an email to the person on
# call, sent through the SMTP settings the app already uses. Required by hand from
# config/initializers/exception_notification.rb, while the app is still booting,
# so it stays plain Ruby with no autoloaded dependencies.
module Projexa
  class ErrorNotifications
    # Errors that are the internet being the internet, not a bug to fix at
    # midnight. Each one would otherwise fill the inbox: bots probing paths,
    # expired sessions, a form resubmitted after a sign-out.
    IGNORED = [
      "ActionController::RoutingError",
      "ActionController::InvalidAuthenticityToken",
      "ActionController::BadRequest",
      "ActionController::UnknownFormat",
      "ActiveRecord::RecordNotFound",
      "ActionPolicy::NotFound",
      "ActionDispatch::Http::MimeNegotiation::InvalidType",
      "AbstractController::ActionNotFound",
      "Mongoid::Errors::DocumentNotFound"
    ].freeze

    def self.call(env: ENV, rails_env: Rails.env)
      new(env: env, rails_env: rails_env)
    end

    def initialize(env: ENV, rails_env: Rails.env)
      @env = env
      @rails_env = rails_env
    end

    # ERROR_EMAIL when set, otherwise the address enquiries already go to: one
    # inbox to watch, not two. Precedence, not both — an error mail that lands in
    # two places is an error mail nobody owns.
    def recipients
      address = @env["ERROR_EMAIL"].to_s.strip.presence || @env["CONTACT_EMAIL"].to_s.strip.presence
      [ address ].compact
    end

    def sender = @env["MAIL_FROM"].to_s.strip.presence || "no-reply@#{base_domain}"

    # Production only, and only when there is somewhere to send it: an app that
    # cannot deliver mail must not boot into a middleware that raises on every
    # exception instead of showing the error page.
    def enabled?
      return false unless @rails_env.to_s == "production"

      recipients.any?
    end

    def email_options
      {
        email_prefix: "[CashPlaner] ",
        sender_address: sender,
        exception_recipients: recipients,
        delivery_method: :smtp
      }
    end

    private

    def base_domain = @env["MAIL_DOMAIN"].to_s.strip.presence || "example.com"
  end
end

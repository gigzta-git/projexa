class ApplicationMailer < ActionMailer::Base
  # MAIL_FROM is what people see; MAIL_REPLY_TO is where their reply goes. They
  # can differ, which is the point: the app can send from a domain address whose
  # mailbox nobody reads, and replies still land somewhere real.
  #
  # A bare address renders as "admin" in an inbox — the local part of the address,
  # which is the least useful word to show. The display name carries the product:
  # set MAIL_FROM_NAME to change it, or put a full "Projexa <admin@…>" in MAIL_FROM.
  default from: -> { Projexa::MailSettings.from_header }

  if ENV["MAIL_REPLY_TO"].to_s.strip.present?
    default reply_to: ENV.fetch("MAIL_REPLY_TO")
  end

  # Outside development there is no "write it to a file" fallback: raising names
  # the missing keys instead of an SMTP authentication error nobody can read.
  before_action :ensure_mail_configured

  private

  def ensure_mail_configured
    # Development writes to tmp/mails and tests use the :test delivery method, so
    # only a real deployment needs to fail loudly.
    return if Projexa::MailSettings.configured? || Rails.env.local?

    raise Projexa::MailSettings::NotConfigured,
          "Email is not configured: set #{Projexa::MailSettings.missing.join(" and ")}."
  end

  layout "mailer"
end

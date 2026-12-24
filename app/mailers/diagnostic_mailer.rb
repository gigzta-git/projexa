# frozen_string_literal: true

# The one message that exists to prove email works: sent by
# `bin/rails 'projexa:mail:test[you@example.com]'`, from the address the app
# really uses, so a green result means real mail will leave.
class DiagnosticMailer < ApplicationMailer
  def test_message(to:)
    @environment = Rails.env
    @from = ENV.fetch("MAIL_FROM", "no-reply@example.com")

    mail to: to, subject: "CashPlaner email test (#{Rails.env})", body: <<~BODY
      If you can read this, CashPlaner can send email from #{Rails.env} through
      #{Projexa::MailSettings.delivery_note.downcase}

      From: #{@from}
    BODY
  end
end

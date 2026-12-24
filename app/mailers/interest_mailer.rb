# frozen_string_literal: true

class InterestMailer < ApplicationMailer
  def notify(interest)
    @interest = interest
    mail to: (ENV["INTEREST_EMAIL"].to_s.strip.presence ||
              ENV["CONTACT_EMAIL"].to_s.strip.presence || "cashplaner@gmail.com"),
         reply_to: interest.email,
         subject: "New CashPlaner interest: #{interest.name}"
  end
end

# frozen_string_literal: true

# The email that brings a teammate in: it carries the only link that sets their
# password, so it is the whole invite.
class InvitationMailer < ApplicationMailer
  def invite(user, invited_by: nil)
    @user = user
    @organization = user.organization
    @invited_by = invited_by
    @token = user.generate_token_for(:invitation)

    mail to: @user.email, subject: "You're invited to #{@organization.name} on CashPlaner"
  end
end

# frozen_string_literal: true

# Preview the invitation at http://localhost:3000/rails/mailers/invitation_mailer
#
# Uses the first real organization and admin so the preview reads like the one
# that would actually go out; falls back to unsaved records when the dev
# database is empty.
class InvitationMailerPreview < ActionMailer::Preview
  def invite
    InvitationMailer.invite(invitee, invited_by: inviter)
  end

  # Someone invited by the platform rather than a named admin.
  def invite_without_inviter
    InvitationMailer.invite(invitee)
  end

  private

  def organization
    Organization.first || Organization.new(name: "Example Org")
  end

  def inviter
    organization.persisted? ? organization.users.find_by(role: :admin) : nil
  end

  def invitee
    user = organization.users.new(
      email: "newcomer@example.com",
      username: "newcomer",
      invited_at: Time.current
    )
    # The token needs an id; an unsaved user has none.
    user.id ||= 1
    user
  end
end

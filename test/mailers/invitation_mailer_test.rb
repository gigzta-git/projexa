# frozen_string_literal: true

require "test_helper"

# The invitation email is the whole invitation, so it has to say who asked, what
# Projexa is, and what to do next — branded like the rest of the product.
class InvitationMailerTest < ActionMailer::TestCase
  setup do
    @org = organizations(:acme)
    @inviter = users(:admin_user)
    @invitee = @org.users.create!(email: "newcomer@example.com", username: "newcomer",
                                 role: :member, invited_at: Time.current)
  end

  test "the invitation names the inviter, the organization and the next step" do
    mail = InvitationMailer.invite(@invitee, invited_by: @inviter)

    assert_equal [ @invitee.email ], mail.to
    assert_equal "You're invited to #{@org.name} on CashPlaner", mail.subject

    body = mail.html_part.body.decoded
    assert_match "Join #{@org.name} on CashPlaner", body
    assert_match @inviter.username, body
    assert_match "Set your password", body
    assert_match "seven days", body
    assert_match "What happens next", body
    # Projexa explains itself: the invitee may never have heard of it.
    assert_match "Set a password and you", body

    # The link that sets the password is in both parts.
    assert_match %r{/invitations/.+/edit}, mail.text_part.body.decoded
    assert_match %r{/invitations/.+/edit}, body
  end

  test "the invitation still reads without an inviter record" do
    mail = InvitationMailer.invite(@invitee)

    body = mail.html_part.body.decoded
    assert_match "Join #{@org.name} on CashPlaner", body
    # ERB escapes the apostrophe in the HTML part.
    assert_match(/organization&#39;s admin/, body)
    assert_match "set up an account for you at", body
  end
end

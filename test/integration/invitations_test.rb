# frozen_string_literal: true

require "test_helper"

# Inviting a teammate: the account exists pending, the email carries the only
# link that sets a password, and nothing signs in until it does.
class InvitationsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @admin = users(:admin_user)
    @org = organizations(:acme)
  end

  test "an admin invites someone, who receives a link and starts pending" do
    sign_in_as @admin

    assert_difference -> { @org.users.count }, 1 do
      perform_enqueued_jobs do
        assert_emails 1 do
          post admin_invitations_path, params: { user: { email: "newperson@example.com", role: "member" } }
        end
      end
    end

    invitee = @org.users.find_by(email: "newperson@example.com")
    assert invitee.invited?, "no password yet"
    assert invitee.member?
    assert_equal "newperson", invitee.username
    body = ActionMailer::Base.deliveries.last.body.encoded
    assert_match(%r{/invitations/}, body, "the email carries the accept link")
    assert_equal "newperson@example.com", ActionMailer::Base.deliveries.last.to.first
  end

  test "an invited person cannot sign in until they accept" do
    invitee = invited_user("stillpending@example.com")

    post sign_in_path, params: { email: invitee.email, password: "" }

    assert_match(%r{/sign_in}, response.location)
    assert_nil Current.user
  end

  test "accepting sets the password, clears the pending flag and signs them in" do
    invitee = invited_user("accept@example.com")
    token = invitee.generate_token_for(:invitation)

    get edit_invitation_path(token: token)
    assert_response :success
    assert_match(/Join #{@org.name}/, response.body)

    patch invitation_path(token: token), params: {
      user: { password: "Secret1*3*5*", password_confirmation: "Secret1*3*5*" }
    }

    assert_redirected_to edit_user_path
    invitee.reload
    refute invitee.invited?
    assert invitee.authenticate("Secret1*3*5*")

    # Signed in from here on: the root sends them on to their own landing page.
    get root_url
    assert_redirected_to edit_user_path
  end

  test "a used or expired link is refused" do
    invitee = invited_user("expired@example.com")
    token = invitee.generate_token_for(:invitation)
    invitee.accept_invitation!(password: "Secret1*3*5*")

    get edit_invitation_path(token: token)

    assert_redirected_to sign_in_path
    assert_match(/expired or was already used/, flash[:alert])
  end

  test "an existing member is not invited twice" do
    sign_in_as @admin

    assert_no_difference -> { @org.users.count } do
      post admin_invitations_path, params: { user: { email: users(:verified_user).email, role: "member" } }
    end

    assert_match(/already part of/, flash[:alert])
  end

  # Inviting an address that never accepted is a resend, not a dead end: the
  # admin asked for the same thing either way.
  test "inviting someone who hasn't accepted sends it again instead of refusing" do
    invitee = invited_user("pending@example.com")
    old_token = invitee.generate_token_for(:invitation)
    sign_in_as users(:admin_user)

    assert_no_difference -> { User.count } do
      assert_emails 1 do
        perform_enqueued_jobs do
          post admin_invitations_path, params: { user: { email: "pending@example.com", role: "member" } }
        end
      end
    end

    assert_redirected_to admin_users_path
    assert_match(/Invitation re-sent to pending@example.com/, flash[:notice])
    invitee.reload
    assert invitee.invited?
    refute_equal old_token, invitee.generate_token_for(:invitation), "the old link is retired"
  end

  test "inviting someone who already accepted is still refused" do
    sign_in_as users(:admin_user)

    assert_no_difference -> { User.count } do
      assert_no_emails do
        post admin_invitations_path, params: { user: { email: users(:verified_user).email, role: "member" } }
      end
    end

    assert_redirected_to admin_users_path
    assert_match(/already part of/, flash[:alert])
    assert_match(/reset their password/, flash[:alert])
  end

  # Waiting on someone? The list can show only them, and says how long the link lasts.
  test "pending invitations can be listed on their own" do
    invitee = invited_user("waiting@example.com")
    sign_in_as users(:admin_user)

    get admin_users_path(role: "pending")

    assert_response :success
    assert_select "a", text: invitee.username
    assert_select "td", text: /Invitation pending/
    assert_select "a[href=?]", admin_user_path(invitee)
    assert_select "a[href=?]", admin_user_path(users(:verified_user)), count: 0
  end

  # A lost invite can be sent again without deleting the pending account.
  test "an admin can resend an invitation" do
    invitee = invited_user("lost@example.com")
    old_token = invitee.generate_token_for(:invitation)
    sign_in_as users(:admin_user)

    assert_no_difference -> { User.count } do
      assert_emails 1 do
        perform_enqueued_jobs do
          post resend_invitation_admin_user_path(invitee)
        end
      end
    end

    assert_redirected_to admin_users_path
    assert_match(/Invitation re-sent to lost@example.com/, flash[:notice])
    invitee.reload
    assert invitee.invited?
    assert_operator invitee.invited_at, :>, 1.minute.ago, "the seven days start again"
    refute_equal old_token, invitee.generate_token_for(:invitation), "the old link is retired"

    mail = ActionMailer::Base.deliveries.last
    assert_equal [ "lost@example.com" ], mail.to
    assert_match(/You're invited to #{@org.name}/, mail.subject)
  end

  test "the users list offers a resend only while someone is pending" do
    invitee = invited_user("waiting@example.com")
    sign_in_as users(:admin_user)

    get admin_users_path

    assert_response :success
    assert_select "table span", text: /Invitation pending/
    assert_select "table form[action=?]", resend_invitation_admin_user_path(invitee), count: 1
    assert_select "form[action=?]", resend_invitation_admin_user_path(users(:verified_user)), count: 0
  end

  test "an accepted user has no invitation left to resend" do
    member = users(:verified_user)
    sign_in_as users(:admin_user)

    assert_no_emails do
      post resend_invitation_admin_user_path(member)
    end

    assert_redirected_to admin_users_path
    assert_match(/has already accepted/, flash[:alert])
  end

  test "a resend is refused when email isn't configured" do
    invitee = invited_user("lost@example.com")
    sign_in_as users(:admin_user)

    with_env("SMTP_USER" => nil, "SMTP_PASSWORD" => nil) do
      assert_no_emails do
        post resend_invitation_admin_user_path(invitee)
      end
    end

    assert_redirected_to admin_users_path
    assert_match(/email isn't set up/i, flash[:alert])
  end

  # The email is the invitation: without mail, don't create an account that can
  # never be activated, and don't claim it was sent.
  test "an invitation is refused when email isn't configured" do
    with_env("SMTP_USER" => nil, "SMTP_PASSWORD" => nil) do
      sign_in_as users(:admin_user)

      assert_no_difference -> { User.count } do
        post admin_invitations_path, params: { user: { email: "newperson@example.com", role: "member" } }
      end
    end

    assert_redirected_to new_admin_invitation_path
    assert_match(/email isn't set up/i, flash[:alert])
    assert_not User.exists?(email: "newperson@example.com")
  end

  test "only an admin can invite" do
    sign_in_as users(:verified_user)
    get new_admin_invitation_path
    assert_redirected_to root_path
  end

  private

  def invited_user(email)
    @org.users.create!(email: email, username: email.split("@").first, role: :member,                       invited_at: Time.current)
  end
end

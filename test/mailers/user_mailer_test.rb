# frozen_string_literal: true

require "test_helper"

class UserMailerTest < ActionMailer::TestCase
  setup do
    @user = users(:verified_user)
  end

  test "password_reset" do
    mail = UserMailer.with(user: @user).password_reset

    assert_equal "Reset your CashPlaner password", mail.subject
    assert_equal [ @user.email ], mail.to
    assert_match "Set a new password", mail.body.encoded
    assert_match "Choose a new password", mail.body.encoded
    assert_match "The link works once, for 20 minutes.", mail.body.encoded
    # Branded, like every other Projexa email.
    assert_match "CashPlaner", mail.body.encoded

    # Both parts carry the link, so a text-only client can still reset.
    assert_match %r{/identity/password_reset/edit}, mail.text_part.body.decoded
    assert_match %r{/identity/password_reset/edit}, mail.html_part.body.decoded
  end
end

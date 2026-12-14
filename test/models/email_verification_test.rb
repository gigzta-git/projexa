# frozen_string_literal: true

require "test_helper"

# Email is mandatory exactly where it has to be proved: a self-serve sign-up. Someone an
# administrator adds can leave it blank, which is how the shop-floor workers exist.
class EmailVerificationTest < ActiveSupport::TestCase
  test "a self-serve account cannot be saved without an address" do
    user = User.new(username: "selfserve", password: "Secret1*3*5*",
                    organization: organizations(:acme), email_verification_required_at: Time.current)

    assert_not user.valid?
    assert_includes user.errors[:email], "is required to confirm your account"
  end

  test "an account an administrator creates needs no address" do
    user = User.new(username: "shopfloor", password: "Secret1*3*5*", organization: organizations(:acme),
                    role: :member)

    assert user.valid?, user.errors.full_messages.to_sentence
    assert user.email_verified?, "nothing to prove, so nothing is blocked"
  end

  test "an account that was never self-served is verified by existing" do
    user = users(:verified_user)

    assert_nil user.email_verification_required_at
    assert user.email_verified?
  end

  test "confirming clears the pending marker, and the marker is what the token is salted with" do
    user = users(:admin_user)
    user.require_email_verification!
    token = user.generate_token_for(:email_verification)

    assert user.email_verification_pending?
    user.verify_email!
    refute user.email_verification_pending?
    assert user.email_verified?
    assert_nil User.find_by_token_for(:email_verification, token), "the link dies with the marker"
  end
end

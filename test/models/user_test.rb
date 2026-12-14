require "test_helper"

class UserTest < ActiveSupport::TestCase
  setup do
    @organization = organizations(:acme)
  end

  test "username allows capitals" do
    user = User.new(email: "test@example.com", password: "password", username: "CamelCase", organization: @organization)
    assert user.valid?
    user.save!
    assert_equal "CamelCase", user.reload.username
  end

  test "username replaces spaces with underscores" do
    user = User.new(email: "test2@example.com", password: "password", username: "Space User", organization: @organization)
    assert user.valid?
    user.save!
    assert_equal "Space_User", user.reload.username
  end

  # --- Avatar removal -------------------------------------------------------

  test "removing the avatar purges it on a successful save" do
    user = users(:verified_user)
    user.avatar.attach(io: File.open(Rails.root.join("test/fixtures/files/small_image.png")),
                       filename: "a.png", content_type: "image/png")
    assert user.avatar.attached?

    user.update!(remove_avatar: "1")

    assert_not user.reload.avatar.attached?
  end

  test "validating does not purge the avatar" do
    user = users(:verified_user)
    user.avatar.attach(io: File.open(Rails.root.join("test/fixtures/files/small_image.png")),
                       filename: "a.png", content_type: "image/png")
    user.save!
    blob_id = user.avatar.blob.id

    # Rendering a form with the "remove avatar" box ticked, or any other
    # validation-only pass, must not destroy the image: only a completed save
    # should. Purging in before_validation destroys the blob here, outside the
    # save transaction, and there is no rollback to save it.
    user.remove_avatar = "1"
    user.valid?

    assert ActiveStorage::Blob.exists?(blob_id), "avatar blob must survive a validation-only pass"
    assert user.reload.avatar.blob.present?
  end

  # --- Roles ---------------------------------------------------------------

  test "admin role check" do
    user = User.new(email: "admin_test@example.com", password: "password", username: "adm_user",
                    role: :admin, organization: @organization)
    assert user.admin?
    assert user.staff?
    assert_not user.super_admin?
  end

  test "a member is a person of the organization and not staff" do
    user = users(:verified_user)

    assert user.member?
    assert_not user.staff?
    assert_equal [ "Member" ], user.role_labels
  end

  test "super_admin needs no organization, and nobody else may" do
    super_admin = User.new(username: "another_super", password: "password", role: :super_admin,
                           organization: @organization)
    refute super_admin.valid?
    assert super_admin.errors[:organization].any?

    lonely_member = User.new(username: "lonely", password: "password", role: :member)
    refute lonely_member.valid?
    assert lonely_member.errors[:organization].any?
  end

  test "only one super_admin may exist" do
    second = User.new(username: "second_super", password: "password", role: :super_admin)

    refute second.valid?
    assert second.errors[:role].any?
  end

  # --- Username and email --------------------------------------------------

  test "generates a username from the email when none is given" do
    user = User.create!(email: "jordan@example.com", password: "password123", organization: @organization)
    assert_equal "jordan", user.username
  end

  test "truncates a long email-derived username to the 20-char limit" do
    user = User.create!(email: "a_very_long_email_address@example.com", password: "password123", organization: @organization)
    assert user.valid?
    assert_operator user.username.length, :<=, 20
    assert_equal "a_very_long_email_ad", user.username
  end

  test "email is optional" do
    user = User.new(username: "noemailuser", password: "password", organization: @organization)
    assert user.valid?, user.errors.full_messages.to_sentence
    user.save!
    assert_nil user.reload.email
  end

  test "multiple users may have no email" do
    User.create!(username: "noemail_a", password: "password", organization: @organization)
    second = User.new(username: "noemail_b", password: "password", organization: @organization)
    assert second.valid?, second.errors.full_messages.to_sentence
  end

  test "blank email is normalized to nil" do
    user = User.create!(username: "blankemail", email: "  ", password: "password", organization: @organization)
    assert_nil user.reload.email
  end

  test "email must still be unique when present" do
    User.create!(username: "has_email", email: "taken@example.com", password: "password", organization: @organization)
    dup = User.new(username: "wants_email", email: "taken@example.com", password: "password", organization: @organization)
    assert_not dup.valid?
    assert_includes dup.errors[:email], "has already been taken"
  end

  test "email format is validated when present" do
    user = User.new(username: "bad_email", email: "nope", password: "password", organization: @organization)
    assert_not user.valid?
    assert_includes user.errors[:email], "is invalid"
  end

  # --- Passwords -----------------------------------------------------------

  test "changing a password needs the current one" do
    user = users(:verified_user)
    user.password = "a-new-password"
    user.password_confirmation = "a-new-password"

    refute user.valid?
    assert user.errors[:password_challenge].any?
  end

  test "an administrator may set a password without the current one" do
    user = users(:verified_user)
    user.changed_by_administrator = true
    user.password = "set-by-an-admin"
    user.password_confirmation = "set-by-an-admin"

    assert user.valid?, user.errors.full_messages.to_sentence
  end

  test "a reset link sets a password without the current one" do
    user = users(:verified_user)
    user.via_password_reset = true
    user.password = "reset-by-link"
    user.password_confirmation = "reset-by-link"

    assert user.valid?, user.errors.full_messages.to_sentence
  end

  test "generates a token for password reset" do
    user = users(:verified_user)
    reset_token = user.generate_token_for(:password_reset)
    assert_equal user, User.find_by_token_for(:password_reset, reset_token)
  end

  # --- Invitations ---------------------------------------------------------

  test "an invited user has no password and is not asked for one" do
    user = users(:invited_user)

    assert user.invited?
    assert user.valid?
  end

  test "accepting an invitation sets the password and clears the flag" do
    user = users(:invited_user)

    assert user.accept_invitation!(password: "chosen-here", password_confirmation: "chosen-here")

    refute user.reload.invited?
    assert user.authenticate("chosen-here")
  end

  test "re-sending an invitation restarts the seven days and retires the old link" do
    user = users(:invited_user)
    old_token = user.generate_token_for(:invitation)

    travel 1.minute do
      user.send_invitation!
    end

    assert_nil User.find_by_token_for(:invitation, old_token)
    assert_equal user, User.find_by_token_for(:invitation, user.generate_token_for(:invitation))
  end
end

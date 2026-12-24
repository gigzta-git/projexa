# frozen_string_literal: true

require "test_helper"

# Mandatory TOTP for super admins, opt-in for admins/other users, org-wide
# requirement, recovery codes and encrypted secret storage.
class TwoFactorTest < ActionDispatch::IntegrationTest
  def totp_for(user)
    ROTP::TOTP.new(user.reload.two_factor_secret).now
  end

  def start_login(user, password: "Secret1*3*5*")
    post sign_in_url, params: { email: user.email.presence || user.username, password: password }
  end

  def complete_setup(user)
    start_login(user)
    follow_redirect!
    follow_redirect! if response.redirect?
    secret = user.reload.ensure_two_factor_secret!
    post two_factor_setup_path, params: { code: ROTP::TOTP.new(secret).now }
    assert_redirected_to two_factor_recovery_codes_path
    follow_redirect!
    assert_response :success
    assert_select "h1", text: "Save your recovery codes"
    assert_equal 8, css_select("code").size
    @recovery_codes = css_select("code").map(&:text)
  end

  def opt_in_via_account(user)
    start_login(user)
    assert_redirected_to edit_user_path if user.email.blank? || !user.project_memberships.exists? && !user.staff?
    follow_redirect! if response.redirect?
    get account_two_factor_setup_path
    assert_response :success
    secret = user.reload.two_factor_secret
    assert secret.present?
    post account_two_factor_setup_path, params: { code: ROTP::TOTP.new(secret).now }
    assert_redirected_to two_factor_recovery_codes_path
    follow_redirect!
    assert_response :success
    assert_select "h1", text: "Save your recovery codes"
    assert_equal 8, css_select("code").size
    @recovery_codes = css_select("code").map(&:text)
  end

  test "a super admin must set up two-factor authentication before signing in" do
    super_admin = users(:super_admin_user)

    start_login(super_admin)
    assert_redirected_to two_factor_path
    follow_redirect!
    assert_redirected_to two_factor_setup_path
    follow_redirect!
    assert_response :success
    assert_select "h1", text: "Set up two-factor authentication"
    assert_select "svg", minimum: 1

    secret = super_admin.reload.two_factor_secret
    assert secret.present?
    assert_not_includes super_admin.two_factor_secret_ciphertext, secret, "TOTP secret must be encrypted at rest"
    assert_nil super_admin.two_factor_enabled_at

    post two_factor_setup_path, params: { code: "000000" }
    assert_response :unprocessable_entity
    assert_nil super_admin.reload.two_factor_enabled_at

    post two_factor_setup_path, params: { code: ROTP::TOTP.new(secret).now }
    assert_redirected_to two_factor_recovery_codes_path
    assert super_admin.reload.two_factor_enabled?
    assert_nil super_admin.two_factor_secret_ciphertext.include?(secret) ? "plain" : nil
    assert_not_includes super_admin.two_factor_recovery_codes_ciphertext, "plain"
    follow_redirect!
    assert_select "h1", text: "Save your recovery codes"
    assert_equal 8, css_select("code").size
    assert_select "a[href=?]", admin_dashboard_path, text: "Continue to DoshDeck"
  end

  test "an admin signs in normally and can opt in to 2FA from account settings" do
    admin = users(:admin_user)

    start_login(admin)
    assert_redirected_to admin_dashboard_path
    assert admin.reload.two_factor_enabled_at.nil?

    follow_redirect!
    get edit_user_path
    assert_response :success
    assert_select "a[href=?]", account_two_factor_setup_path, text: "Set up"

    get account_two_factor_setup_path
    assert_response :success
    assert_select "h1", text: "Set up two-factor authentication"
    secret = admin.reload.two_factor_secret
    assert secret.present?

    post account_two_factor_setup_path, params: { code: "000000" }
    assert_response :unprocessable_entity
    assert_nil admin.reload.two_factor_enabled_at

    post account_two_factor_setup_path, params: { code: ROTP::TOTP.new(secret).now }
    assert_redirected_to two_factor_recovery_codes_path
    assert admin.reload.two_factor_enabled?
    follow_redirect!
    assert_select "h1", text: "Save your recovery codes"
    assert_equal 8, css_select("code").size
  end

  test "an enabled admin is challenged for a code and can sign in with TOTP or a recovery code" do
    admin = users(:admin_user)
    opt_in_via_account(admin)
    recovery_code = @recovery_codes.first
    get two_factor_recovery_codes_path
    assert_redirected_to root_path

    # Sign out by clearing the integration session cookies; a new login hits the challenge.
    reset!
    start_login(admin)
    assert_redirected_to two_factor_path
    follow_redirect!
    assert_response :success
    assert_select "h1", text: "Two-factor authentication"

    post two_factor_path, params: { code: "000000" }
    assert_response :unprocessable_entity
    assert_select "[role='alert']", text: /didn't match/

    travel 31.seconds do
      post two_factor_path, params: { code: totp_for(admin) }
      assert_redirected_to admin_dashboard_path
    end

    # A recovery code works once.
    reset!
    start_login(admin)
    follow_redirect!
    post two_factor_path, params: { code: recovery_code }
    assert_redirected_to admin_dashboard_path

    reset!
    start_login(admin)
    follow_redirect!
    post two_factor_path, params: { code: recovery_code }
    assert_response :unprocessable_entity
  end

  test "a member without the org requirement signs in normally, but the org admin can require 2FA for everyone" do
    member = users(:verified_user)
    start_login(member)
    assert_redirected_to edit_user_path

    admin = users(:admin_user)
    sign_in_as(admin)
    patch admin_organization_settings_path, params: { organization: { require_two_factor: "1" } }
    assert admin.organization.reload.require_two_factor?

    reset!
    start_login(member)
    assert_redirected_to two_factor_path

    reset!
    start_login(admin)
    assert_redirected_to two_factor_path
  end

  test "an existing super admin session without 2FA is sent to setup on the next request" do
    super_admin = users(:super_admin_user)
    sign_in_as(super_admin)
    super_admin.update_columns(two_factor_enabled_at: nil)

    get admin_dashboard_path
    assert_redirected_to two_factor_setup_path
    follow_redirect!
    assert_response :success
    assert_select "h1", text: "Set up two-factor authentication"
  end

  test "the sign-in pending step expires and a direct two-factor request without a pending login is sent back to sign in" do
    get two_factor_path
    assert_redirected_to sign_in_path

    super_admin = users(:super_admin_user)
    start_login(super_admin)
    travel 20.minutes do
      get two_factor_path
      assert_redirected_to sign_in_path
    end
  end
end

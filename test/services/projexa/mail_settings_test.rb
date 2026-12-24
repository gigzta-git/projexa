# frozen_string_literal: true

require "test_helper"

# Whether email can leave the app, and what to say when it can't.
class Projexa::MailSettingsTest < ActiveSupport::TestCase
  test "configured when both SMTP keys are present" do
    with_env("SMTP_USER" => "user@smtp-brevo.com", "SMTP_PASSWORD" => "key") do
      assert Projexa::MailSettings.configured?
      assert_empty Projexa::MailSettings.missing
      assert_match(/Brevo/, Projexa::MailSettings.delivery_note)
    end
  end

  test "the missing keys are named" do
    with_env("SMTP_USER" => nil, "SMTP_PASSWORD" => nil) do
      refute Projexa::MailSettings.configured?
      assert_equal %w[SMTP_USER SMTP_PASSWORD], Projexa::MailSettings.missing
      assert_match(/tmp\/mails/, Projexa::MailSettings.delivery_note)
    end
  end

  test "the admin banner says email is not set up" do
    with_env("SMTP_USER" => nil, "SMTP_PASSWORD" => nil) do
      assert_match(/Email isn.t set up/, banner_for_admin)
    end
  end

  private

  # Requests go through the same layout the admin sees.
  def banner_for_admin
    session = ActionDispatch::Integration::Session.new(Rails.application)
    admin = users(:admin_user)
    session.post "/sign_in", params: { email: admin.email, password: "Secret1*3*5*" }
    secret = admin.reload.ensure_two_factor_secret!
    session.post "/two_factor/setup", params: { code: ROTP::TOTP.new(secret).now }
    session.get "/admin/dashboard"
    session.response.body
  end
end

# frozen_string_literal: true

require "test_helper"

# Where a production exception goes. Wrong here means either silence or an inbox
# full of bot traffic.
class Projexa::ErrorNotificationsTest < ActiveSupport::TestCase
  def notifier(env = {}, rails_env: "production")
    Projexa::ErrorNotifications.call(env: env, rails_env: ActiveSupport::EnvironmentInquirer.new(rails_env))
  end

  test "production reports to ERROR_EMAIL" do
    n = notifier({ "ERROR_EMAIL" => "oncall@example.com", "CONTACT_EMAIL" => "other@example.com" })

    assert n.enabled?
    assert_equal [ "oncall@example.com" ], n.recipients
  end

  test "it falls back to the contact inbox, and then to nobody" do
    assert_equal [ "contact@example.com" ], notifier({ "CONTACT_EMAIL" => "contact@example.com" }).recipients
    assert_empty notifier({}).recipients
    refute notifier({}).enabled?, "no address means no middleware"
  end

  test "blank values are treated as unset" do
    assert_empty notifier({ "ERROR_EMAIL" => "  ", "CONTACT_EMAIL" => "" }).recipients
  end

  test "development and test never install it" do
    env = { "ERROR_EMAIL" => "oncall@example.com" }

    refute notifier(env, rails_env: "development").enabled?
    refute notifier(env, rails_env: "test").enabled?
  end

  test "the sender is MAIL_FROM, keeping it on the domain the app already sends from" do
    n = notifier({ "ERROR_EMAIL" => "oncall@example.com", "MAIL_FROM" => "admin@example.com" })

    assert_equal "admin@example.com", n.email_options[:sender_address]
    assert_equal "[CashPlaner] ", n.email_options[:email_prefix]
  end

  test "the noisy exceptions are ignored, and a real bug is not" do
    ignored = Projexa::ErrorNotifications::IGNORED

    assert_includes ignored, "ActiveRecord::RecordNotFound"
    assert_includes ignored, "ActionController::RoutingError"
    assert_includes ignored, "ActionController::InvalidAuthenticityToken"
    refute_includes ignored, "NoMethodError"
    refute_includes ignored, "StandardError"
  end
end

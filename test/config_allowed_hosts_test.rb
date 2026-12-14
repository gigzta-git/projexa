# frozen_string_literal: true

require "test_helper"
require Rails.root.join("config/allowed_hosts")

# A site that redirects example.com → www.example.com must answer on both, or the
# host it redirects to is blocked with a 403.
class ConfigAllowedHostsTest < ActiveSupport::TestCase
  def hosts(env) = ProjexaConfig::AllowedHosts.call(env: env)

  test "a bare APP_HOST is allowed with its subdomain form" do
    result = hosts("APP_HOST" => "example.com")

    assert_includes result, "example.com"
    assert_includes result, ".example.com"
  end

  test "www is allowed when the app lives on www" do
    result = hosts("APP_HOST" => "www.example.com")

    assert_includes result, "www.example.com"
    assert_includes result, ".example.com", "the apex and any subdomain"
  end

  test "a scheme or port in APP_HOST is stripped" do
    result = hosts("APP_HOST" => "https://www.example.com:443/")

    assert_includes result, "www.example.com"
    refute(result.any? { |host| host.include?("://") })
  end

  test "extra hosts can be named" do
    result = hosts("APP_HOST" => "example.com", "ALLOWED_HOSTS" => "staging.example.com, localhost")

    assert_includes result, "staging.example.com"
    assert_includes result, "localhost"
  end

  test "the render hostname is used when APP_HOST is unset" do
    result = hosts("RENDER_EXTERNAL_HOSTNAME" => "projexa-abc.onrender.com")

    assert_includes result, "projexa-abc.onrender.com"
    assert_includes result, ".onrender.com"
  end
end

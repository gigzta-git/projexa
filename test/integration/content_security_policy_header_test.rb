# frozen_string_literal: true

require "test_helper"

# Pins that the Content Security Policy header is actually sent, with the
# directives the app depends on. The companion system test asserts the browser
# reports no violations.
class ContentSecurityPolicyHeaderTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:verified_user)
    sign_in_as @user
  end

  test "sends a CSP header with the expected directives" do
    get admin_dashboard_url

    csp = response.headers["Content-Security-Policy"]
    assert csp.present?, "expected a Content-Security-Policy header"

    assert_includes csp, "default-src 'self'"
    assert_includes csp, "object-src 'none'"
    assert_includes csp, "frame-ancestors 'none'"
    assert_includes csp, "base-uri 'self'"
    assert_includes csp, "form-action 'self'"
    # Direct uploads XHR to the bucket, so connect-src must allow it.
    assert_includes csp, "storage.googleapis.com"
  end

  test "script-src carries a non-empty nonce" do
    get admin_dashboard_url

    csp = response.headers["Content-Security-Policy"]
    assert_match(/script-src[^;]*'nonce-[A-Za-z0-9+\/=]{16,}'/, csp,
                 "script-src must carry a real nonce, not an empty one: #{csp}")
    assert_no_match(/nonce-''/, csp)
  end

  # The app ships no inline executable script on purpose. The nonce is per
  # request, and Turbo renders the next page inside the document that is already
  # loaded — so an inline script it re-runs carries a nonce that document's
  # policy never saw, and the browser blocks it. That is exactly how the
  # service-worker bootstrap used to fail on in-place navigation.
  test "renders no inline executable script" do
    get admin_dashboard_url

    # importmap-rails' entry point is an inline module by design ("import
    # \"application\""); it is the only one allowed, and it is generated rather
    # than written here.
    generated = [ %(import "application") ]
    inline = css_select("script").reject { |node| node["src"].present? }
                                 .reject { |node| %w[importmap application/json].include?(node["type"].to_s) }
                                 .reject { |node| generated.include?(node.text.strip) }

    assert_empty inline.map { |node| node.text.strip[0, 80] },
                 "inline script(s) would be blocked by script-src when Turbo renders a page in place"
  end
end

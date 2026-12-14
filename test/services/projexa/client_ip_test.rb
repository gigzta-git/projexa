# frozen_string_literal: true

require "test_helper"

# Cloudflare is in front of the app, so the socket address is an edge node, not the
# visitor. Everything that allowlists an address has to ask this, not Rails.
class Projexa::ClientIpTest < ActiveSupport::TestCase
  def request_with(remote: "162.158.164.154", cf: nil)
    ActionDispatch::TestRequest.create("REMOTE_ADDR" => remote).tap do |request|
      request.headers["CF-Connecting-IP"] = cf if cf
    end
  end

  test "the Cloudflare header wins over the edge's address" do
    assert_equal "124.148.91.74", Projexa::ClientIp.from(request_with(cf: "124.148.91.74"))
  end

  test "without the header the socket address is all there is" do
    assert_equal "162.158.164.154", Projexa::ClientIp.from(request_with)
  end

  test "an IPv6 visitor is reported as themselves" do
    assert_equal "2401:4900:1c00::1", Projexa::ClientIp.from(request_with(cf: "2401:4900:1c00::1"))
  end

  test "private and nonsense values are refused, so an allowlist cannot be spoofed" do
    [ "10.0.0.1", "192.168.1.5", "127.0.0.1", "not-an-ip", "", "::1" ].each do |value|
      assert_equal "162.158.164.154", Projexa::ClientIp.from(request_with(cf: value)),
                   "#{value.inspect} must not be trusted as a client address"
    end
  end
end

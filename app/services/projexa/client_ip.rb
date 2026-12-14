# frozen_string_literal: true

require "ipaddr"

# The address a person is actually at.
#
# Cloudflare terminates TLS in front of Render, so the socket address Rails sees is a
# Cloudflare edge (162.158.x.x was showing up as the "client" in production), and
# `request.remote_ip` therefore returns Cloudflare rather than the visitor. Cloudflare
# puts the real address in CF-Connecting-IP on every proxied request.
#
# Only that header is trusted, and only when it parses as a public address: an
# allowlist built on private ranges would let anyone claim 10.0.0.1.
module Projexa::ClientIp
  module_function

  def from(request)
    forwarded = request.headers["CF-Connecting-IP"].to_s.strip
    return forwarded if public_address?(forwarded)

    request.remote_ip
  end

  def public_address?(value)
    address = IPAddr.new(value.to_s)
    return false unless address.ipv4? || address.ipv6?

    !(address.loopback? || address.private? || address.link_local?)
  rescue IPAddr::Error
    false
  end
end

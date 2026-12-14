# frozen_string_literal: true

# "What address do you see for me?" — plain text, no login, noindex. It answers the one
# question that costs a round trip every time an IP allowlist appears not to work.
class ClientIpsController < ApplicationController
  skip_before_action :authenticate, only: :show
  skip_before_action :store_location, only: :show

  def show
    response.headers["X-Robots-Tag"] = "noindex, nofollow"
    render plain: <<~TEXT
      client:            #{Projexa::ClientIp.from(request)}
      cf-connecting-ip:  #{request.headers["CF-Connecting-IP"].presence || "(not set)"}
      x-forwarded-for:   #{request.headers["X-Forwarded-For"].presence || "(not set)"}
      socket address:    #{request.remote_ip}
    TEXT
  end
end

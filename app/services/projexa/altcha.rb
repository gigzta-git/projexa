# frozen_string_literal: true

require "base64"
require "json"

# Server side of the ALTCHA proof-of-work challenge used on the public interest
# form. Challenges are signed with a stable app secret (or an explicit env
# override) and verified locally without any external service call.
module Projexa::Altcha
  CHALLENGE_LIFETIME = 300
  CHALLENGE_COST = 5_000

  module_function

  def challenge
    Altcha::V2.create_challenge(
      Altcha::V2::CreateChallengeOptions.new(
        algorithm: "PBKDF2/SHA-256",
        cost: CHALLENGE_COST,
        expires_at: Time.now + CHALLENGE_LIFETIME,
        hmac_signature_secret: hmac_secret,
        hmac_key_signature_secret: key_secret
      )
    ).to_h
  end

  def verified?(payload)
    return false if payload.blank?

    decoded = JSON.parse(Base64.decode64(payload.to_s))
    return false unless decoded["challenge"].is_a?(Hash) && decoded["solution"].is_a?(Hash)

    challenge = Altcha::V2::Challenge.from_h(decoded["challenge"])
    solution = Altcha::V2::Solution.new(
      counter: decoded.dig("solution", "counter"),
      derived_key: decoded.dig("solution", "derivedKey")
    )
    Altcha::V2.verify_solution(
      challenge, solution,
      hmac_signature_secret: hmac_secret,
      hmac_key_signature_secret: key_secret
    ).verified
  rescue StandardError => e
    Rails.logger.warn "ALTCHA verification failed: #{e.class}: #{e.message}"
    false
  end

  def hmac_secret
    ENV["ALTCHA_HMAC_SECRET"].to_s.strip.presence || derived_secret("altcha-hmac")
  end

  def key_secret
    ENV["ALTCHA_HMAC_KEY_SECRET"].to_s.strip.presence || derived_secret("altcha-key")
  end

  def derived_secret(purpose)
    Rails.application.key_generator.generate_key(purpose, 32).unpack1("H*")
  end
end

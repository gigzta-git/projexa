# frozen_string_literal: true

# Small authenticated-encryption helper for at-rest secrets such as TOTP seeds
# and recovery codes. Keys are derived from the app's secret_key_base.
module Projexa::SecretBox
  module_function

  def encrypt(value)
    return nil if value.blank?

    encryptor.encrypt_and_sign(value.to_s)
  end

  def decrypt(value)
    return nil if value.blank?

    encryptor.decrypt_and_verify(value.to_s)
  rescue ActiveSupport::MessageEncryptor::InvalidMessage, ArgumentError
    nil
  end

  def encryptor
    @encryptor ||= ActiveSupport::MessageEncryptor.new(
      Rails.application.key_generator.generate_key("doshdeck-two-factor", 32),
      cipher: "aes-256-gcm"
    )
  end
end

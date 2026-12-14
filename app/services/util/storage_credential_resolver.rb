module Util
  class StorageCredentialResolver
    def self.call
      new.call
    end

    def call
      # 1. Primary: Environment variable containing the service-account JSON.
      #    This is the recommended way to supply credentials in every
      #    environment (set GCS_CREDENTIALS_JSON in .env locally, or as a
      #    secret in production).
      if ENV["GCS_CREDENTIALS_JSON"].present?
        begin
          return JSON.parse(ENV["GCS_CREDENTIALS_JSON"])
        rescue JSON::ParserError => e
          Rails.logger.error "Util::StorageCredentialResolver: Invalid JSON in GCS_CREDENTIALS_JSON: #{e.message}"
        end
      end

      # 2. Secondary: a key file on disk. Point GCS_KEY_FILE at the path, or
      #    drop a key at one of the conventional locations below. Useful for
      #    mounted secrets (e.g. /etc/secrets on some PaaS providers).
      key_file = [
        ENV["GCS_KEY_FILE"],
        "/etc/secrets/gcs.json",
        Rails.root.join("config/secrets/gcs.json").to_s
      ].compact.find { |path| File.exist?(path) }

      if key_file
        Rails.logger.info "Util::StorageCredentialResolver: Using key file at #{key_file}"
        return key_file
      end

      # 3. Fallback: nil. Active Storage will then fall back to Application
      #    Default Credentials (ADC) if available.
      Rails.logger.warn "Util::StorageCredentialResolver: No credentials found in ENV or on disk."
      nil
    end
  end
end

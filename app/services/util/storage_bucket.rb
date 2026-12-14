# frozen_string_literal: true

module Util
  # The bucket is per environment, and there is more than one bucket behind this
  # app at any time — a previous one kept for its old objects while a new one takes
  # uploads. A guessed default files uploads in the wrong bucket without a word, so
  # anything that needs the bucket asks for it and fails loudly instead.
  class StorageBucket
    # The services in config/storage.yml that actually reach GCS.
    GCS_SERVICES = %w[local google].freeze

    class MissingError < StandardError; end

    class << self
      def name!(env: ENV)
        bucket = env["GCS_BUCKET"].to_s.strip
        if bucket.empty?
          raise MissingError, <<~MESSAGE.strip
            GCS_BUCKET is not set: refusing to guess which bucket uploads belong in.
            The bucket is per environment, and more than one exists at a time, so it
            is never defaulted.
          MESSAGE
        end

        bucket
      end

      # Called at boot, for the environments that store uploads in GCS only.
      #
      # Not in config/storage.yml: that file is rendered whole whenever Active
      # Storage builds its service configurations — the test environment
      # included, which uses the Disk service and has no bucket at all. A raise
      # there failed every test in CI with "GCS_BUCKET is not set".
      def verify!(service: Rails.application.config.active_storage.service, env: ENV)
        return unless GCS_SERVICES.include?(service.to_s)

        name!(env: env)
      end
    end
  end
end

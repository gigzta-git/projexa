# frozen_string_literal: true

require "net/http"

module Util
  # The bucket's CORS rule is browser-facing configuration the app never sees:
  # it is what lets the browser PUT a direct upload straight to GCS. The rule
  # lives outside the app, so it drifts silently — a missing production origin
  # shows up only as "No 'Access-Control-Allow-Origin' header" in a user's
  # console while every server-side test stays green.
  #
  # config/gcs_cors.json is the single source of truth. `rake gcs:cors` applies
  # it (needs storage.buckets.get and storage.buckets.update), and
  # `rake gcs:cors:check` proves it with a real preflight, which needs no bucket
  # permission at all.
  class GcsCors
    CONFIG_PATH = Rails.root.join("config/gcs_cors.json")

    # What Active Storage's GCS service puts on a direct upload
    # (ActiveStorage::Service::GCSService#headers_for_direct_upload), i.e. what
    # the browser must be allowed to send for the preflight to pass.
    REQUIRED_METHOD = "PUT"
    REQUIRED_REQUEST_HEADERS = %w[content-type content-md5 content-disposition].freeze

    class PreflightError < StandardError; end

    class << self
      def rules
        @rules ||= JSON.parse(File.read(CONFIG_PATH)).map do |rule|
          {
            origin: Array(rule["origin"]),
            method: Array(rule["method"]),
            response_header: Array(rule["responseHeader"]),
            max_age_seconds: rule["maxAgeSeconds"]
          }
        end
      end

      # Every origin a browser may upload from: the rule's own list plus any
      # extra hosts a deploy supplies in GCS_CORS_ORIGINS (staging, previews).
      def origins
        (rules.flat_map { |rule| rule[:origin] } + env_origins).uniq
      end

      def env_origins
        ENV["GCS_CORS_ORIGINS"].to_s.split(",").map(&:strip).reject(&:blank?)
      end

      # The preflight a browser sends before a direct upload, so the answer is
      # the one a real upload would get. Returns the response headers, downcased.
      def preflight(origin:, bucket:, probe_key: "cors-probe/probe")
        uri = URI("https://storage.googleapis.com/#{bucket}/#{probe_key}")
        request = Net::HTTP::Options.new(uri)
        request["Origin"] = origin
        request["Access-Control-Request-Method"] = REQUIRED_METHOD
        request["Access-Control-Request-Headers"] = REQUIRED_REQUEST_HEADERS.join(",")

        response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 10) do |http|
          http.request(request)
        end
        response.each_header.to_h
      rescue StandardError => e
        raise PreflightError, "preflight for #{origin} against #{bucket} failed: #{e.class}: #{e.message}"
      end

      # Everything a browser would refuse, in words that say what to change.
      def problems(origin:, headers:)
        problems = []
        allowed_origin = headers["access-control-allow-origin"].to_s
        if allowed_origin.blank?
          problems << "#{origin}: no Access-Control-Allow-Origin — the rule does not list this origin"
        elsif allowed_origin != "*" && allowed_origin != origin
          problems << "#{origin}: the rule answers #{allowed_origin.inspect} instead"
        end

        methods = list_header(headers["access-control-allow-methods"], upcase: true)
        if methods.any? && !methods.include?(REQUIRED_METHOD)
          problems << "#{origin}: #{REQUIRED_METHOD} is not allowed (allowed: #{methods.join(', ')})"
        end

        allowed_headers = list_header(headers["access-control-allow-headers"])
        if allowed_headers.any? && !allowed_headers.include?("*")
          missing = REQUIRED_REQUEST_HEADERS - allowed_headers
          if missing.any?
            problems << "#{origin}: the upload's request headers are not allowed: #{missing.join(', ')}"
          end
        end

        problems
      end

      # The whole check, one entry per origin. An empty list means that origin's
      # uploads will pass the browser's preflight.
      def check(bucket:)
        origins.index_with do |origin|
          problems(origin: origin, headers: preflight(origin: origin, bucket: bucket))
        end
      end

      private

      def list_header(value, upcase: false)
        parts = value.to_s.split(",").map(&:strip).reject(&:blank?)
        upcase ? parts.map(&:upcase) : parts.map(&:downcase)
      end
    end
  end
end

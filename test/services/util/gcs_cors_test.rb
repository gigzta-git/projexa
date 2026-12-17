# frozen_string_literal: true

require "test_helper"

module Util
  # The bucket's CORS rule is the only thing standing between a picked photo and
  # storage.googleapis.com: the PUT never reaches Rails. It lives outside the
  # app, so it drifts — a production host missing from the rule is invisible to
  # every other test and shows up as "Direct upload failed ... Status: 0" in a
  # user's console. These pin both halves: the config that gets applied, and the
  # judgement applied to the bucket's real preflight answer.
  class GcsCorsTest < ActiveSupport::TestCase
    def preflight_headers(allow_origin: "*",
                          methods: "GET,PUT,POST,DELETE,OPTIONS,HEAD",
                          allow_headers: "Origin,Content-Type,Content-MD5,Content-Disposition")
      {
        "access-control-allow-origin" => allow_origin,
        "access-control-allow-methods" => methods,
        "access-control-allow-headers" => allow_headers
      }
    end

    test "a rule that allows the upload passes" do
      problems = GcsCors.problems(
        origin: "https://app.example.com",
        headers: preflight_headers(allow_origin: "https://app.example.com")
      )

      assert_empty problems
    end

    test "a wildcard origin and wildcard request headers pass" do
      problems = GcsCors.problems(
        origin: "https://app.example.com",
        headers: preflight_headers(allow_headers: "*")
      )

      assert_empty problems
    end

    test "an origin the rule does not list is reported" do
      problems = GcsCors.problems(
        origin: "https://staging.example.com",
        headers: preflight_headers(allow_origin: nil, methods: nil, allow_headers: nil)
      )

      assert_equal 1, problems.size
      assert_match(/no Access-Control-Allow-Origin/, problems.first)
      assert_match(/staging\.example\.com/, problems.first)
    end

    test "a rule that answers for a different origin is reported" do
      problems = GcsCors.problems(
        origin: "https://staging.example.com",
        headers: preflight_headers(allow_origin: "https://app.example.com")
      )

      assert_equal 1, problems.size
      assert_match(/answers "https:\/\/app\.example\.com" instead/, problems.first)
    end

    test "a rule without PUT is reported" do
      problems = GcsCors.problems(
        origin: "http://localhost:3000",
        headers: preflight_headers(methods: "GET,HEAD")
      )

      assert_equal 1, problems.size
      assert_match(/PUT is not allowed/, problems.first)
    end

    test "a rule that drops Content-MD5 is reported" do
      problems = GcsCors.problems(
        origin: "http://localhost:3000",
        headers: preflight_headers(allow_headers: "Origin,Content-Type,Content-Disposition")
      )

      assert_equal 1, problems.size
      assert_match(/content-md5/, problems.first)
    end

    test "the config covers every origin browsers upload from" do
      %w[http://127.0.0.1:3000 http://localhost:3000
         https://projexa-zd42.onrender.com].each do |origin|
        assert_includes GcsCors.origins, origin
      end
    end

    test "it does not list hosts that no longer exist" do
      refute_includes GcsCors.origins, "https://app.example.com",
                      "a dead origin in the rule is what made the check read as noise"
      refute_includes GcsCors.origins, "https://staging.example.com"
      refute_includes GcsCors.origins, "https://www.example.com", "template placeholders are gone"
      refute_includes GcsCors.origins, "https://example.com"
    end

    test "a deploy can add an origin without editing the file" do
      original = ENV["GCS_CORS_ORIGINS"]
      ENV["GCS_CORS_ORIGINS"] = "https://staging.example.com, https://preview.example.com"
      begin
        assert_includes GcsCors.origins, "https://staging.example.com"
        assert_includes GcsCors.origins, "https://preview.example.com"
      ensure
        ENV["GCS_CORS_ORIGINS"] = original
      end
    end

    test "the applied rule allows the upload's method and headers" do
      rule = GcsCors.rules.first

      assert_includes rule[:method], GcsCors::REQUIRED_METHOD
      GcsCors::REQUIRED_REQUEST_HEADERS.each do |header|
        allowed = rule[:response_header].map(&:downcase)
        assert_includes allowed, header
      end
    end
  end
end

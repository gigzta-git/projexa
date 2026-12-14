# frozen_string_literal: true

require "test_helper"
require "erb"
require "yaml"

# Storage configuration is per environment and is not exercised by the test
# suite (tests upload to the Disk service), so a wrong bucket name here fails
# nowhere until real photos land in the wrong place. There are two real buckets
# behind this app — a previous bucket kept for its old objects sits next to the one
# taking uploads today — and this file used to default to whichever was oldest.
class StorageConfigTest < ActiveSupport::TestCase
  def render_storage_yml
    erb = ERB.new(Rails.root.join("config/storage.yml").read)
    YAML.safe_load(erb.result(binding), aliases: true)
  end

  test "the configured bucket is the one the environment names" do
    original = ENV["GCS_BUCKET"]
    ENV["GCS_BUCKET"] = "example-bucket"
    begin
      %w[local google].each do |service|
        assert_equal "example-bucket", render_storage_yml.fetch(service).fetch("bucket")
      end
    ensure
      ENV["GCS_BUCKET"] = original
    end
  end

  # CI runs with no GCS_BUCKET at all. This file is rendered whole whenever
  # Active Storage builds its services, in the test environment too, so a raise
  # in it fails every test — which is exactly what happened once.
  test "renders without a bucket, for the environments that store on disk" do
    original = ENV["GCS_BUCKET"]
    ENV["GCS_BUCKET"] = nil
    begin
      assert_nil render_storage_yml.fetch("google").fetch("bucket")
    ensure
      ENV["GCS_BUCKET"] = original
    end
  end

  test "neither the bucket nor the project falls back to a hard-coded default" do
    source = Rails.root.join("config/storage.yml").read

    # ENV.fetch("GCS_BUCKET", "some-bucket") is how a stale bucket name used to
    # sneak in; no default at all is the point.
    refute_match(/ENV\.fetch\("GCS_BUCKET",/, source,
                 "a default bucket name files uploads in whatever that bucket is")
    refute_match(/ENV\.fetch\("GCS_PROJECT",/, source,
                 "a default project id is a guess at which project the app lives in")
  end
end

# frozen_string_literal: true

require "test_helper"

module Util
  # The bucket name is the one setting whose absence is dangerous rather than
  # noisy: the previous bucket still exists next door, so a default files new
  # uploads where nobody looks. These pin the two halves of getting that right —
  # never guess, and only demand the name where uploads actually go to GCS.
  class StorageBucketTest < ActiveSupport::TestCase
    test "returns the bucket the environment names" do
      assert_equal "example-bucket", StorageBucket.name!(env: { "GCS_BUCKET" => "example-bucket" })
      assert_equal "example-bucket", StorageBucket.name!(env: { "GCS_BUCKET" => " example-bucket " })
    end

    test "refuses to guess when the bucket is missing or blank" do
      [ {}, { "GCS_BUCKET" => nil }, { "GCS_BUCKET" => "" }, { "GCS_BUCKET" => "  " } ].each do |env|
        error = assert_raises(StorageBucket::MissingError) { StorageBucket.name!(env: env) }
        assert_match(/GCS_BUCKET is not set/, error.message)
        assert_match(/never defaulted/, error.message)
      end
    end

    test "boots a GCS environment only when a bucket is named" do
      assert_equal "example-bucket",
                   StorageBucket.verify!(service: :google, env: { "GCS_BUCKET" => "example-bucket" })
      assert_raises(StorageBucket::MissingError) do
        StorageBucket.verify!(service: :google, env: {})
      end
    end

    test "does not demand a bucket from an environment that stores on disk" do
      # CI is exactly this: the test environment uses the Disk service, has no
      # bucket configured, and must still boot and run the whole suite.
      assert_nil StorageBucket.verify!(service: :test, env: {})
      assert_nil StorageBucket.verify!(service: :disk, env: {})
    end
  end
end

require "test_helper"

module Util
  class StorageCredentialResolverTest < ActiveSupport::TestCase
    test "returns JSON from ENV if present" do
      old_val = ENV["GCS_CREDENTIALS_JSON"]
      ENV["GCS_CREDENTIALS_JSON"] = { "project_id" => "env-project" }.to_json
      begin
        result = StorageCredentialResolver.call
        assert_equal "env-project", result["project_id"]
      ensure
        ENV["GCS_CREDENTIALS_JSON"] = old_val
      end
    end

    test "returns file path if ENV is missing and file exists" do
      old_val = ENV["GCS_CREDENTIALS_JSON"]
      ENV["GCS_CREDENTIALS_JSON"] = nil
      begin
        # We know one of these paths exists in the test env or we can mock File.exist?
        mock_path = "/etc/secrets/gcs.json"

        File.stub :exist?, ->(path) { path == mock_path } do
          result = StorageCredentialResolver.call
          assert_equal mock_path, result
        end
      ensure
        ENV["GCS_CREDENTIALS_JSON"] = old_val
      end
    end

    test "returns nil if no credentials found" do
      old_val = ENV["GCS_CREDENTIALS_JSON"]
      ENV["GCS_CREDENTIALS_JSON"] = nil
      begin
        File.stub :exist?, false do
          result = StorageCredentialResolver.call
          assert_nil result
        end
      ensure
        ENV["GCS_CREDENTIALS_JSON"] = old_val
      end
    end
  end
end

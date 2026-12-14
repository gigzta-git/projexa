# frozen_string_literal: true

require "test_helper"

class HoneypotBlockingTest < ActionDispatch::IntegrationTest
  test "visiting the honeypot trap bans the IP address" do
    original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    begin
      # Simulate a scraper clicking the hidden link
      get honeypot_trap_path, env: { "REMOTE_ADDR" => "192.168.1.5" }

      # 1. Ensure the trap itself returns success (so the bot doesn't know it was caught)
      assert_response :success

      # 2. Check that the IP was actually banned in the cache
      assert Rails.cache.read("banned_ip_192.168.1.5")

      # 3. Simulate the same bot trying to visit a public page (sign in)
      get sign_in_path, env: { "REMOTE_ADDR" => "192.168.1.5" }, headers: { "X-Test-Block-Bots" => "1" }

      # The bot must now receive a 403 Forbidden on normal pages
      assert_response :forbidden
      assert_equal "Access Denied. Your IP has been temporarily banned for scraping.", response.body

      # 4. Another user with a normal IP should NOT be blocked
      get sign_in_path, env: { "REMOTE_ADDR" => "203.0.113.1" }, headers: { "X-Test-Block-Bots" => "1" }
      assert_response :success

    ensure
      Rails.cache = original_cache
    end
  end
end

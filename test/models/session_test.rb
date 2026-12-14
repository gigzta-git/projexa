# frozen_string_literal: true

require "test_helper"
require "minitest/mock"

class SessionTest < ActiveSupport::TestCase
  setup do
    @user = users(:verified_user)
  end

  test "should set user_agent and ip_address on create" do
    Current.user_agent = "Mozilla/5.0"
    Current.ip_address = "1.2.3.4"

    session = @user.sessions.create!
    assert_equal "Mozilla/5.0", session.user_agent
    assert_equal "1.2.3.4", session.ip_address
  end

  test "should use default test values if Current is blank in test environment" do
    Current.user_agent = nil
    Current.ip_address = nil

    session = @user.sessions.create!
    assert_equal "Test User Agent", session.user_agent
    assert_equal "127.0.0.1", session.ip_address
  end

  test "a new session gets an expiry one inactivity window out" do
    session = @user.sessions.create!

    assert session.expires_at.present?
    assert_in_delta Session::INACTIVITY_TIMEOUT.from_now, session.expires_at, 5.seconds
    assert_not session.expired?
  end

  test "a session past its expiry is expired" do
    session = @user.sessions.create!
    session.update_columns(expires_at: 1.minute.ago)

    assert session.expired?
    assert_includes Session.expired, session
    assert_not_includes Session.active, session
  end

  test "touch_seen! slides the inactivity window forward" do
    session = @user.sessions.create!
    session.update_columns(last_seen_at: 2.days.ago, expires_at: 1.day.from_now)

    session.touch_seen!

    assert_in_delta Session::INACTIVITY_TIMEOUT.from_now, session.reload.expires_at, 5.seconds
  end

  test "touch_seen! does not write on every request" do
    session = @user.sessions.create!(last_seen_at: 10.seconds.ago)
    previous = session.updated_at

    session.touch_seen!

    assert_equal previous, session.reload.updated_at
  end

  test "should capture UA and IP when Rails.env.test? is stubbed as false" do
    Rails.env.stub :test?, false do
      Current.user_agent = "Real UA"
      Current.ip_address = "8.8.8.8"
      session = @user.sessions.create!
      assert_equal "Real UA", session.user_agent
      assert_equal "8.8.8.8", session.ip_address
    end
  end

  test "log_suspicious_change warns when the IP changes outside tests" do
    session = @user.sessions.create!(ip_address: "1.1.1.1")

    Rails.env.stub :test?, false do
      Current.ip_address = "2.2.2.2"

      mock_logger = Minitest::Mock.new
      mock_logger.expect :warn, nil, [ /Session IP changed/ ]

      Rails.stub :logger, mock_logger do
        session.log_suspicious_change
      end
      mock_logger.verify
      assert true
    end
  end
end

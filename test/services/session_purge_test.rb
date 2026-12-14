# frozen_string_literal: true

require "test_helper"

class SessionPurgeTest < ActiveSupport::TestCase
  setup do
    @user = users(:verified_user)
  end

  def session_expiring_at(time)
    session = @user.sessions.create!
    session.update_columns(expires_at: time)
    session
  end

  test "deletes sessions past their expiry" do
    expired = session_expiring_at(1.minute.ago)

    assert_difference -> { Session.count }, -1 do
      SessionPurge.call
    end
    assert_not Session.exists?(expired.id)
  end

  test "keeps sessions that have not expired" do
    live = session_expiring_at(1.day.from_now)

    SessionPurge.call

    assert Session.exists?(live.id)
  end

  test "keeps a session expiring exactly at the cutoff (boundary is exclusive)" do
    cutoff = 1.hour.ago
    boundary = session_expiring_at(cutoff)

    SessionPurge.call(before: cutoff)

    assert Session.exists?(boundary.id), "a session expiring exactly at the cutoff should survive"
  end

  test "never deletes a session with no expiry set" do
    # Defensive: a NULL expires_at must not be treated as 'expired since forever'.
    session = @user.sessions.create!
    session.update_columns(expires_at: nil)

    SessionPurge.call

    assert Session.exists?(session.id)
  end

  test "returns the number of rows deleted" do
    2.times { session_expiring_at(1.minute.ago) }
    session_expiring_at(1.day.from_now)

    assert_equal 2, SessionPurge.call
  end

  test "is idempotent" do
    session_expiring_at(1.minute.ago)

    assert_equal 1, SessionPurge.call
    assert_equal 0, SessionPurge.call
  end
end

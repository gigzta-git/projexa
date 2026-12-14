# frozen_string_literal: true

require "test_helper"

# Brute force defence: per username, with a wait that doubles. No third party.
class Projexa::LoginThrottleTest < ActiveSupport::TestCase
  setup { @store = ActiveSupport::Cache::MemoryStore.new }

  def fail_login(username = "jo@example.com", times: 1)
    times.times { Projexa::LoginThrottle.record_failure!(username: username, store: @store) }
  end

  test "the first five mistakes cost nothing" do
    fail_login(times: 4)

    assert_nil Projexa::LoginThrottle.retry_after(username: "jo@example.com", store: @store)
    refute Projexa::LoginThrottle.locked?(username: "jo@example.com", store: @store)
  end

  test "the sixth failure locks the account for a minute" do
    fail_login(times: 6)

    wait = Projexa::LoginThrottle.retry_after(username: "jo@example.com", store: @store)
    assert wait.present?
    assert_in_delta 60, wait, 5
    assert Projexa::LoginThrottle.locked?(username: "jo@example.com", store: @store)
  end

  test "each further failure doubles the wait, then caps" do
    6.times { fail_login }
    assert_in_delta 60, Projexa::LoginThrottle.retry_after(username: "jo@example.com", store: @store), 5

    fail_login(times: 2)   # 7th, 8th
    assert_in_delta 240, Projexa::LoginThrottle.retry_after(username: "jo@example.com", store: @store), 10

    # And it never becomes a life sentence.
    30.times { fail_login }
    assert_operator Projexa::LoginThrottle.retry_after(username: "jo@example.com", store: @store), :<=, 30 * 60
  end

  test "a lock only affects that username" do
    fail_login("jo@example.com", times: 6)

    assert Projexa::LoginThrottle.locked?(username: "jo@example.com", store: @store)
    refute Projexa::LoginThrottle.locked?(username: "sam@example.com", store: @store)
  end

  test "case and whitespace cannot shake off a lock" do
    fail_login("Jo@Example.com ", times: 6)

    assert Projexa::LoginThrottle.locked?(username: "jo@example.com", store: @store)
  end

  test "a successful sign-in clears the record" do
    fail_login(times: 6)
    Projexa::LoginThrottle.clear!(username: "jo@example.com", store: @store)

    assert_equal 0, Projexa::LoginThrottle.failures(username: "jo@example.com", store: @store)
    refute Projexa::LoginThrottle.locked?(username: "jo@example.com", store: @store)
  end
end

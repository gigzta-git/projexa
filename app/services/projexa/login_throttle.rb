# frozen_string_literal: true

# Brute force, stopped where it happens: per username, with a wait that doubles.
#
# A rate limit per IP politely allows thousands of attempts an hour and does nothing
# against attempts spread over many addresses — but a password guesser always needs
# the same *username*, so the username is the thing worth locking. Someone typing
# their own password correctly never touches this.
#
# No third party, no widget: a cache counter and a timestamp.
module Projexa::LoginThrottle
  # Five mistakes in a session is a person; the sixth gets a minute to think.
  FREE_ATTEMPTS = 5
  BASE_WAIT = 1.minute
  MAX_WAIT = 30.minutes

  module_function

  # Seconds to wait, or nil when the account may try now.
  def retry_after(username:, store: Rails.cache)
    locked_until = store.read(lock_key(username))
    return nil if locked_until.blank?

    remaining = locked_until.to_i - Time.current.to_i
    remaining.positive? ? remaining : nil
  end

  def locked?(username:, store: Rails.cache) = !retry_after(username: username, store: store).nil?

  # One failed attempt: count it, and start (or extend) a lock once the free
  # attempts are used.
  def record_failure!(username:, store: Rails.cache)
    key = count_key(username)
    count = (store.read(key) || 0) + 1
    store.write(key, count, expires_in: 1.hour)
    return count if count <= FREE_ATTEMPTS

    # 1, 2, 4, 8 … minutes, capped. The counter keeps climbing so the wait does too.
    wait = [ BASE_WAIT * (2**(count - FREE_ATTEMPTS - 1)), MAX_WAIT ].min
    store.write(lock_key(username), wait.from_now.to_i, expires_in: wait)
    count
  end

  # A correct password clears the record: the person proved who they are.
  def clear!(username:, store: Rails.cache)
    store.delete(count_key(username))
    store.delete(lock_key(username))
  end

  def failures(username:, store: Rails.cache) = store.read(count_key(username)) || 0

  # Lower-cased and trimmed so "Jo@Example.com " cannot shake off a lock.
  def normalise(username) = username.to_s.downcase.strip

  def count_key(username) = "login-failures:#{normalise(username)}"
  def lock_key(username) = "login-locked:#{normalise(username)}"
end

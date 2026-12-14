# frozen_string_literal: true

# Deletes session rows that are past their inactivity expiry.
#
# Session#expired? destroys a row only when that session is next *used*. An
# abandoned session — the common case, where the browser is simply closed — is
# never used again, so without this sweep every login that ends that way leaves a
# row in the table forever.
#
# Two callers:
#   - SessionsController#create, after a successful sign-in (opportunistic).
#   - bin/rails sessions:purge_expired, for a cron/manual run and the initial
#     backfill. This app uses the :async job adapter rather than Solid Queue, so
#     config/recurring.yml does not run in production.
class SessionPurge
  def self.call(before: Time.current)
    new(before: before).call
  end

  def initialize(before: Time.current)
    @cutoff = before
  end

  # Returns the number of rows deleted. `delete_all` is deliberate: a session has
  # no dependents and needs no callbacks, so this stays a single statement rather
  # than loading each row.
  #
  # Rows with a NULL expires_at are never matched (a beginless range does not
  # match NULL), so a session created before the expiry columns existed — or by
  # some future code path that forgot to set them — is never swept by accident.
  def call
    Session.where(expires_at: ...@cutoff).delete_all
  end
end

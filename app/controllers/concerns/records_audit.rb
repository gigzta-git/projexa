# frozen_string_literal: true

# Recording an administrator's change, in one call. The audit row is written before the
# record is destroyed, so a deletion is still attributable after the record is gone.
#
# Never raises: AuditEvent.record! logs and swallows its own failures, because a trail
# is worth less than the action it describes.
module RecordsAudit
  extend ActiveSupport::Concern

  private

  def audit!(record, kind, metadata: {})
    return if record.nil? || Current.user.nil?

    AuditEvent.record!(auditable: record, kind: kind, user: Current.user, metadata: metadata)
  end
end

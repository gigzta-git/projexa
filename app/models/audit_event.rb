# frozen_string_literal: true

# One thing an administrator did to a record the organization owns — a user, the
# organization's own settings. Append-only: rows are never edited, and they
# disappear with the record they describe.
class AuditEvent < ApplicationRecord
  # What an administrator can do to the things an organization owns. Generic verbs,
  # because the record says what was changed and the kind says how.
  # `support_access` is a person, not a change: the platform owner reading an
  # organization's file they do not belong to. It is recorded on the record they
  # looked at, so that organization's trail says so.
  KINDS = %w[created updated deleted confirmed certified issued support_access].freeze

  belongs_to :auditable, polymorphic: true
  belongs_to :user, optional: true

  validates :kind, inclusion: { in: KINDS }

  scope :newest_first, -> { order(created_at: :desc, id: :desc) }

  class << self
    # Records an event. Never raises into the caller's action: an audit row is worth
    # less than the thing it describes, so a failure is logged and swallowed.
    def record!(auditable:, kind:, user: Current.user, metadata: {}, at: nil)
      # A savepoint: if this row cannot be written, only this insert is undone. Without
      # it a rescued failure inside the caller's transaction leaves the whole
      # transaction aborted.
      transaction(requires_new: true) do
        create!(auditable: auditable, kind: kind.to_s, user: user, metadata: metadata || {},
                created_at: at || Time.current)
      end
    rescue StandardError => e
      Rails.logger.warn "AuditEvent: could not record #{kind} for #{auditable&.class&.name}##{auditable&.id}: #{e.class}: #{e.message}"
      nil
    end
  end

  # What the trail prints for this event, in words that name the subject.
  def description
    label = metadata["label"].presence || subject_label
    base = case kind
    when "created" then "#{label} created"
    when "updated" then "#{label} updated"
    when "deleted" then "#{label} deleted"
    when "confirmed" then "#{label} confirmed — applied to the forecast"
    when "certified" then "#{label} certified — replaced by a payment certificate"
    when "issued" then "#{label} issued — sent to the client"
    when "support_access" then "Opened by support (#{metadata["file"].presence || "a file"})"
    else kind.to_s.humanize
    end
    if metadata["admin_override"]
      owner = metadata["owner_username"].presence || "owner ##{metadata["owner_id"]}"
      base += " — admin override for #{owner}"
    end
    base
  end

  def actor
    user&.username || "system"
  end

  def subject_label
    return "record" if auditable.nil?

    auditable.try(:audit_label).presence ||
      auditable.try(:name).presence ||
      auditable.try(:username).presence ||
      auditable.class.model_name.human
  end
end

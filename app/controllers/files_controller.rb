# frozen_string_literal: true

# Every stored file — an organization's logo, a user's avatar — comes through here.
# Active Storage's own proxy only asks whether the signed id is genuine, never who is
# asking, so a link that leaks keeps working for anybody who has it. This shadows
# those routes and answers the question that was missing: is the caller a member of
# the organization that owns the record?
#
# Anything unrecognised is a 404 rather than a 403: a file that is not yours should be
# indistinguishable from one that does not exist.
class FilesController < ApplicationController
  def show
    blob = ActiveStorage::Blob.find_signed(params[:signed_id])
    return head :not_found if blob.nil?

    record = blob.attachments.first&.record
    organization = organization_for(record)
    return head :not_found if organization.nil?
    return head :not_found unless permitted?(record, organization)

    record_support_access(blob, record, organization)

    expires_in ActiveStorage.service_urls_expire_in
    send_data blob.download,
              filename: blob.filename.sanitized,
              type: blob.content_type,
              disposition: "inline"
  rescue ActiveStorage::FileNotFoundError
    # The id was genuine, the object is gone from the bucket.
    head :not_found
  end

  # Variants are disabled in this app (config.active_storage.variant_processor = :disabled), so no
  # representation URL is ever generated. Answer plainly if one is guessed at.
  def unavailable
    head :not_found
  end

  private

  def permitted?(record, organization)
    return true if Current.user.super_admin?
    return false if Current.user.organization_id.nil? || organization.id != Current.user.organization_id

    # A file hanging off a cash flow's plan is only for people who can open that
    # cash flow (its owner, someone it is shared with, or an admin).
    if record.respond_to?(:cash_flow)
      return Current.user.staff? || record.cash_flow&.visible_to?(Current.user).present?
    end
    return Current.user.accessible_project?(record.project) if record.respond_to?(:project)

    true
  end

  # The organization a blob belongs to, whichever kind of record it hangs off.
  def organization_for(record)
    case record
    when Organization then record
    when User then record.organization
    when PaymentCertificate, ProjectImport then record.project&.organization
    end
  end

  # Support looking inside an organization that is not theirs is worth a line in its trail.
  def record_support_access(blob, record, organization)
    return unless Current.user.super_admin?
    return if organization.id == Current.user.organization_id

    AuditEvent.record!(
      auditable: audit_subject_for(record),
      kind: :support_access,
      metadata: { "file" => blob.filename.to_s, "record" => record&.class&.name }
    )
  end

  def audit_subject_for(record)
    case record
    when User then record.organization || record
    when PaymentCertificate, ProjectImport then record.project&.organization || record
    else record
    end
  end
end

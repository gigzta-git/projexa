# Every object in the bucket belongs to an organisation, so every key says which:
# `org-12/photos/2026-12/<token>` for a direct upload (the controller supplies the
# kind and the month), `org-12/<token>` for anything attached the ordinary way — an
# organisation logo, a user avatar, a file added from the console.
#
# The direct-upload controller knows the kind, so it files its own key and this hook
# leaves it alone. Everything else passes through here, where the only thing known is
# who was signed in.
#
# Reads and writes stay scoped by the database — blobs are reached through the record
# that owns them — so the prefix is operational, not a security boundary: it makes one
# tenant's objects a single listing in the bucket, exportable and deletable as a unit.
ActiveSupport.on_load(:active_storage_blob) do
  before_create :prefix_key_with_organisation

  private

  def prefix_key_with_organisation
    organization_id = Current.user&.organization_id
    return if organization_id.nil?
    return if key.to_s.start_with?("org-")

    self[:key] = "org-#{organization_id}/#{key}"
  end
end

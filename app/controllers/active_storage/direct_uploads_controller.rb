# frozen_string_literal: true

# Active Storage's direct-upload endpoint ships as an engine controller that
# inherits from ActiveStorage::BaseController (NOT ApplicationController), so
# neither the app-wide `authenticate` before_action nor
# `set_current_request_details` runs for it. Left at the default, anyone —
# signed in or not — could request signed upload URLs and push arbitrary files
# (any size, any type) into the storage bucket.
#
# This override mirrors the engine's implementation and adds two guards: the
# caller must hold a valid session, and the declared content type / byte size
# must match what the app actually accepts.
class ActiveStorage::DirectUploadsController < ActiveStorage::BaseController
  # Kept in sync with ImageValidatable::ALLOWED_TYPES.
  ALLOWED_CONTENT_TYPES = %w[image/jpeg image/png image/webp].freeze
  MAX_BYTE_SIZE = 10.megabytes

  # The bucket is shared by every upload in the app, so every key says whose it is,
  # what kind of object it is, and roughly when: `org-12/photos/2026-12/<token>`.
  # That is how a tenant's objects can be listed, exported or deleted without
  # walking the database, and how "the photos from last month" is a prefix rather
  # than a query.
  #
  # The kind comes from the widget doing the uploading (the photo slot, the
  # signature pad) and is whitelisted here, so a caller cannot invent one; the month
  # comes from this server's clock. Keys are written once and never change, so this
  # shape applies to new uploads only — older objects keep the shape they were
  # written with.
  #
  # Keys are opaque and URLs are signed, so this is an operational convenience,
  # not a security boundary.
  KINDS = %w[photos signatures].freeze

  before_action :authenticate
  before_action :validate_blob_metadata

  def create
    blob = ActiveStorage::Blob.create_before_direct_upload!(**blob_args, key: upload_key)
    render json: direct_upload_json(blob)
  end

  private
    # This controller sits outside ApplicationController, so the same session
    # cookie is resolved here by hand: the signed :session_token holds a
    # Session id, which identifies the signed-in user.
    def current_user
      return @current_user if defined?(@current_user)

      @current_user = Session.find_by(id: cookies.signed[:session_token])&.user
    end

    def authenticate
      return if current_user

      store_location
      redirect_to main_app.sign_in_path, status: :see_other
    end

    def store_location
      session[:user_return_to] = request.fullpath if request.get? || request.head?
    end

    # Reject anything outside the app's upload policy BEFORE a blob is created,
    # so oversized/wrongly-typed objects never reach the bucket.
    def validate_blob_metadata
      unless ALLOWED_CONTENT_TYPES.include?(blob_content_type)
        return render json: { error: "File type not allowed" }, status: :unprocessable_entity
      end

      return unless blob_byte_size > MAX_BYTE_SIZE

      render json: { error: "File is too large" }, status: :unprocessable_entity
    end

    def blob_content_type
      params.dig(:blob, :content_type).to_s
    end

    def blob_byte_size
      params.dig(:blob, :byte_size).to_i
    end

    def blob_args
      params.expect(blob: [ :filename, :byte_size, :checksum, :content_type, metadata: {} ]).to_h.symbolize_keys
    end

    # `org-12/photos/2026-12/<token>`; a plain root key when nobody is signed in to an
    # organisation, which is the shape Active Storage generated before any of this.
    def upload_key
      [ organization_prefix, kind, month, ActiveStorage::Blob.generate_unique_secure_token ]
        .compact.join("/")
    end

    # nil for anything not on the list, so the parameter cannot introduce a path.
    def kind
      params[:kind].to_s.presence_in(KINDS)
    end

    def month = Time.current.utc.strftime("%Y-%m")

    # A user always belongs to an organisation; a session without one (a platform
    # admin looking at the app) falls back to the flat `intake/` key.
    def organization_prefix
      organization_id = current_user&.organization_id
      organization_id && "org-#{organization_id}"
    end

    def direct_upload_json(blob)
      blob.as_json(root: false, methods: :signed_id).merge(direct_upload: {
        url: blob.service_url_for_direct_upload,
        headers: blob.service_headers_for_direct_upload
      })
    end
end

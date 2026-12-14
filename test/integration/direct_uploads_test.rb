# frozen_string_literal: true

require "test_helper"

# The Active Storage direct-upload endpoint is an engine controller that does
# not inherit from ApplicationController, so it must be guarded explicitly.
# These tests pin that guard: anonymous callers get no upload URL, and only
# images within the app's size/type policy are accepted.
class DirectUploadsTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:verified_user) # acme intake
  end

  def blob_params(content_type: "image/png", byte_size: 1024)
    {
      blob: {
        filename: "test.png",
        byte_size: byte_size,
        checksum: Digest::MD5.base64digest("test"),
        content_type: content_type
      }
    }
  end

  test "an anonymous caller cannot create a direct upload" do
    assert_no_difference "ActiveStorage::Blob.count" do
      post rails_direct_uploads_url, params: blob_params
    end
    assert_response :redirect
    assert_no_match(/"signed_id"/, response.body)
  end

  test "an authenticated user can create a direct upload for an allowed image" do
    sign_in_as @user

    assert_difference "ActiveStorage::Blob.count", 1 do
      post rails_direct_uploads_url, params: blob_params
    end
    assert_response :success
    assert response.parsed_body["signed_id"].present?
  end

  test "rejects a content type outside the app's upload policy" do
    sign_in_as @user

    assert_no_difference "ActiveStorage::Blob.count" do
      post rails_direct_uploads_url, params: blob_params(content_type: "application/pdf")
    end
    assert_response :unprocessable_entity
  end

  test "rejects a file larger than the size policy" do
    sign_in_as @user

    assert_no_difference "ActiveStorage::Blob.count" do
      post rails_direct_uploads_url, params: blob_params(byte_size: 11.megabytes)
    end
    assert_response :unprocessable_entity
  end

  # Where an object is filed: whose it is, what kind, and roughly when.
  test "a photo is filed under its organisation, kind and month" do
    sign_in_as @user

    post rails_direct_uploads_url(kind: "photos"), params: blob_params

    assert_response :success
    assert_match %r{\Aorg-#{@user.organization_id}/photos/\d{4}-\d{2}/[A-Za-z0-9]+\z},
                 blob_for(response).key,
                 "tenant, kind and month are all readable from the key"
  end

  test "a signature is filed apart from photos" do
    sign_in_as @user

    post rails_direct_uploads_url(kind: "signatures"), params: blob_params

    assert_response :success
    assert_match %r{\Aorg-#{@user.organization_id}/signatures/\d{4}-\d{2}/}, blob_for(response).key
  end

  test "the month is this server's clock, in UTC" do
    # Signed in inside the block: a session cookie minted "before" the travel is
    # already expired by the time the request asks for it.
    travel_to Time.utc(2027, 3, 9, 23, 30) do
      sign_in_as @user

      assert_difference "ActiveStorage::Blob.count", 1 do
        post rails_direct_uploads_url(kind: "photos"), params: blob_params
      end

      assert_match %r{\Aorg-#{@user.organization_id}/photos/2027-03/}, ActiveStorage::Blob.order(:id).last.key
    end
  end

  test "two organisations never share a prefix" do
    sign_in_as @user
    post rails_direct_uploads_url(kind: "photos"), params: blob_params
    ours = blob_for(response).key

    sign_in_as users(:other_user)
    post rails_direct_uploads_url(kind: "photos"), params: blob_params
    theirs = blob_for(response).key

    refute_equal ours.split("/").first, theirs.split("/").first
  end

  test "a caller cannot choose a kind, a folder or a month of its own" do
    sign_in_as @user

    [ "../../etc", "logos", "intake", "photos/../secrets" ].each do |kind|
      post rails_direct_uploads_url(kind: kind), params: blob_params

      assert_response :success, "kind #{kind.inspect} was not accepted"
      key = blob_for(response).key
      assert_equal 3, key.split("/").length, "kind #{kind.inspect} became a prefix: #{key}"
      assert key.start_with?("org-#{@user.organization_id}/"), "kind #{kind.inspect} lost the organisation prefix"
    end
  end

  private
    def blob_for(response)
      ActiveStorage::Blob.find_signed!(response.parsed_body["signed_id"])
    end
end

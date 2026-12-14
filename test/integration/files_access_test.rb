# frozen_string_literal: true

require "test_helper"

# Logos and avatars are served by the app rather than by Active Storage's own proxy,
# which only checks that the signed id is genuine — never who is asking. These tests
# are the promise: a file is served only to someone who may see the record it belongs
# to, and a support look inside another organization is recorded.
class FilesAccessTest < ActionDispatch::IntegrationTest
  setup do
    @org = organizations(:acme)
    @other_org = organizations(:globex)
    @admin = users(:admin_user)
    @member = users(:verified_user)
    @outsider = users(:other_user)
    @super_admin = users(:super_admin_user)
  end

  def attach_avatar!(user)
    user.avatar.attach(io: File.open(Rails.root.join("test/fixtures/files/small_image.png")),
                       filename: "avatar.png", content_type: "image/png")
    user.avatar
  end

  def attach_logo!(organization)
    organization.logo.attach(io: File.open(Rails.root.join("test/fixtures/files/small_image.png")),
                             filename: "logo.png", content_type: "image/png")
    organization.logo
  end

  def file_path(attachment, kind: "proxy")
    blob = attachment.blob
    "/rails/active_storage/blobs/#{kind}/#{blob.signed_id}/#{blob.filename}"
  end

  test "a stranger gets nothing: no session, no file" do
    file = attach_avatar!(@member)

    get file_path(file)

    assert_redirected_to sign_in_path
    assert_not_equal "image/png", response.media_type
  end

  test "a member of the organization gets the file" do
    file = attach_avatar!(@member)
    sign_in_as @admin

    get file_path(file)

    assert_response :success
    assert_equal "image/png", response.media_type
  end

  test "the organization's logo is served to its own people" do
    file = attach_logo!(@org)
    sign_in_as @member

    get file_path(file)

    assert_response :success
    assert_equal "image/png", response.media_type
  end

  test "someone from another organization is answered 404, not 403" do
    file = attach_avatar!(@member)
    sign_in_as @outsider

    get file_path(file)
    assert_response :not_found

    # Their own organization's files are still theirs.
    get file_path(attach_avatar!(@outsider))
    assert_response :success
  end

  test "the platform super admin may read any file, and the look is recorded" do
    file = attach_logo!(@org)
    sign_in_as @super_admin

    assert_difference -> { AuditEvent.where(kind: "support_access").count }, 1 do
      get file_path(file)
      assert_response :success
    end

    event = AuditEvent.where(kind: "support_access").last
    assert_equal @org, event.auditable
    assert_equal "logo.png", event.metadata["file"]
  end

  test "a signed id that is not genuine is a 404" do
    sign_in_as @admin

    get "/rails/active_storage/blobs/proxy/not-a-real-signed-id/nope.png"

    assert_response :not_found
  end

  test "a representation URL answers 404: variants are disabled" do
    sign_in_as @admin

    get "/rails/active_storage/representations/proxy/abc/xyz/nope.png"

    assert_response :not_found
  end
end

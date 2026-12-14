require "test_helper"
class OrgLogoUploadTest < ActionDispatch::IntegrationTest
  test "admin can upload and remove an org logo via settings" do
    admin = users(:admin_user)
    org = admin.organization
    sign_in_as(admin)

    file = fixture_file_upload("small_image.png", "image/png")
    patch admin_organization_settings_url, params: { organization: { time_zone: org.time_zone, logo: file } }
    assert_response :redirect
    assert org.reload.logo.attached?, "logo should be attached after upload"
    assert_match %r{\Aorg-#{org.id}/}, org.logo.blob.key,
                 "every object in the bucket is filed under its organisation"

    # Remove it
    patch admin_organization_settings_url, params: { organization: { time_zone: org.time_zone, remove_logo: "1" } }
    assert_response :redirect
    assert_not org.reload.logo.attached?, "logo should be removed"
  end
end

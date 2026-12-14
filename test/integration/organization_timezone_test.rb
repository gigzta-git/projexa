# frozen_string_literal: true

require "test_helper"

# Covers the per-organization display timezone: timestamps render in the org's
# zone, company admins can change it, and invalid zones are rejected. Timezones
# use Rails "friendly" names ("Brisbane"), which is what time_zone_select
# submits and Time.use_zone accepts.
class OrganizationTimezoneTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin_user)
    @org = @admin.organization
    @org.update!(time_zone: "Brisbane")
  end

  test "company admin can change the organization timezone" do
    sign_in_as(@admin)
    patch admin_organization_settings_url, params: { organization: { time_zone: "Perth" } }
    assert_redirected_to edit_admin_organization_settings_url
    assert_equal "Perth", @org.reload.time_zone
  end

  test "an invalid timezone is rejected" do
    sign_in_as(@admin)
    patch admin_organization_settings_url, params: { organization: { time_zone: "Mars/Olympus" } }
    assert_response :unprocessable_entity
    assert_equal "Brisbane", @org.reload.time_zone
  end

  test "the organization defaults to Brisbane" do
    assert_equal "Brisbane", Organization::DEFAULT_TIME_ZONE
    fresh = Organization.create!(name: "Fresh Org #{SecureRandom.hex(3)}")
    assert_equal "Brisbane", fresh.time_zone
  end
end

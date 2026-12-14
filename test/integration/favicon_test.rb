# frozen_string_literal: true

require "test_helper"

# The tab icon is the Projexa mark. Asset paths carry a digest, so the assertions
# match on the name, not the tail.
class FaviconTest < ActionDispatch::IntegrationTest
  test "the signed-in app advertises the icons" do
    sign_in_as users(:verified_user)
    get root_path

    assert_response :success
    assert_select "link[rel='icon'][type='image/svg+xml'][href*='icon'][href$='.svg']"
    assert_select "link[rel='icon'][type='image/png'][href*='favicon_32x32']"
    assert_select "link[rel='apple-touch-icon'][href*='icon-192']"
  end

  # Every admin screen had no icon links, so the browser asked for /favicon.ico, got a
  # 404 and kept whatever icon it had cached from an earlier visit.
  test "the admin screens advertise them too" do
    sign_in_as users(:admin_user)

    [ admin_dashboard_path, admin_users_path, admin_activity_index_path ].each do |path|
      get path
      assert_response :success
      assert_select "link[rel='icon'][type='image/svg+xml'][href*='icon'][href$='.svg']"
      assert_select "link[rel='icon'][type='image/png'][href*='favicon_32x32']"
    end
  end

  # The path browsers ask for by name when a page carries no icon link.
  test "the fallback favicon is served" do
    get "/favicon.ico"

    assert_response :success
    assert File.exist?(Rails.root.join("public/favicon.ico"))
  end

  test "the icon files are present" do
    %w[icon.svg icon-192.png icon-512.png favicon_16x16.png favicon_32x32.png].each do |name|
      assert File.exist?(Rails.root.join("app/assets/images", name)), "#{name} is missing"
    end
  end
end

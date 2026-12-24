# frozen_string_literal: true

require "test_helper"

# Public PWA files: manifest, service worker, offline fallback and layout wiring.
class PwaTest < ActionDispatch::IntegrationTest
  test "the web app manifest is served with installable metadata" do
    get pwa_manifest_path

    assert_response :success
    assert_match %r{\Aapplication/manifest\+json}, response.headers["Content-Type"]
    assert_equal "no-cache", response.headers["Cache-Control"]

    manifest = JSON.parse(response.body)
    assert_equal "DoshDeck", manifest["name"]
    assert_equal "DoshDeck", manifest["short_name"]
    assert_equal "/", manifest["start_url"]
    assert_equal "/", manifest["scope"]
    assert_equal "standalone", manifest["display"]
    assert_equal "#14263D", manifest["theme_color"]

    icons = manifest["icons"].index_by { |icon| icon["src"] }
    assert_equal "192x192", icons.dig("/icon-192.png", "sizes")
    assert_equal "512x512", icons.dig("/icon-512.png", "sizes")
    assert File.exist?(Rails.root.join("public/icon-192.png"))
    assert File.exist?(Rails.root.join("public/icon-512.png"))
  end

  test "the root-scoped service worker serves offline fallback and shell caching code" do
    get pwa_service_worker_path

    assert_response :success
    assert_match %r{\Atext/javascript}, response.headers["Content-Type"]
    assert_equal "no-cache", response.headers["Cache-Control"]
    assert_equal "/", response.headers["Service-Worker-Allowed"]
    assert_includes response.body, 'request.mode === "navigate"'
    assert_includes response.body, 'const OFFLINE_URL = "/offline"'
    assert_includes response.body, "self.skipWaiting()"
    assert_includes response.body, "self.clients.claim()"
    assert_includes response.body, "doshdeck-shell-"
    assert_includes response.body, 'url.pathname.startsWith("/assets/")'
    assert_not_includes response.body, "caches.put(request, response)" # navigations are never stored
  end

  test "the offline page is standalone and not indexable" do
    get pwa_offline_path

    assert_response :success
    assert_equal "no-cache", response.headers["Cache-Control"]
    assert_select "meta[name='robots'][content='noindex, nofollow']"
    assert_select "h1", text: /offline/i
    assert_select "a[href='/']", text: "Try again"
  end

  test "both layouts link the manifest and register the service worker" do
    get root_path
    assert_response :success
    assert_select "link[rel='manifest'][href=?]", pwa_manifest_path
    assert_select "body[data-service-worker-path=?]", pwa_service_worker_path

    sign_in_as users(:admin_user)
    get admin_dashboard_path
    assert_response :success
    assert_select "link[rel='manifest'][href=?]", pwa_manifest_path
    assert_select "body[data-service-worker-path=?]", pwa_service_worker_path
  end
end

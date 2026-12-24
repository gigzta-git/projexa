# frozen_string_literal: true

# Public PWA files: the web app manifest, a root-scoped service worker and the
# offline fallback page. These must be available without a signed-in session so
# the browser can fetch them before installation and while offline.
class PwaController < ActionController::Base
  # These are public GET-only browser files (manifest, service worker, offline
  # page); the service worker is fetched as JavaScript without an XHR header.
  skip_forgery_protection
  layout false

  def manifest
    response.headers["Cache-Control"] = "no-cache"
    render body: manifest_payload.to_json, content_type: "application/manifest+json"
  end

  def service_worker
    response.headers["Cache-Control"] = "no-cache"
    response.headers["Service-Worker-Allowed"] = "/"
    @cache_version = cache_version
    render template: "pwa/service_worker", formats: [ :js ], content_type: "text/javascript"
  end

  def offline
    response.headers["Cache-Control"] = "no-cache"
    render template: "pwa/offline", formats: [ :html ]
  end

  private

  def manifest_payload
    {
      id: "/",
      name: "DoshDeck",
      short_name: "DoshDeck",
      description: "Cash-flow forecasting for construction projects.",
      start_url: "/",
      scope: "/",
      display: "standalone",
      background_color: "#F3F4F8",
      theme_color: "#14263D",
      categories: [ "business", "finance", "productivity" ],
      icons: [
        { src: "/icon-192.png", sizes: "192x192", type: "image/png", purpose: "any" },
        { src: "/icon-512.png", sizes: "512x512", type: "image/png", purpose: "any" },
        { src: "/icon.svg", sizes: "any", type: "image/svg+xml", purpose: "any" }
      ]
    }
  end

  # A new deployment gets a fresh cache namespace. RENDER_GIT_COMMIT is set by
  # Render; the fallback keeps local development deterministic.
  def cache_version
    ENV["RENDER_GIT_COMMIT"].to_s.gsub(/[^a-zA-Z0-9]/, "").first(12).presence || "v1"
  end
end

import "@hotwired/turbo-rails"
import "chartkick"
import "Chart.bundle"
import "altcha"
import "controllers"

// Chartkick destroys every chart on any Turbo render (including frame renders),
// which would wipe a graph just drawn inside an updated Reporting frame. Every
// Chartkick chart must be drawn through the reporting-chart Stimulus controller,
// which owns its lifecycle (add a type value for chart types other than LineChart).
window.Chartkick?.configure({ autoDestroy: false })
import "@rails/activestorage"
import "custom_confirm"

// Enable View Transitions globally for smooth slide effects
import { Turbo } from "@hotwired/turbo-rails"
window.Turbo = Turbo
Turbo.config.viewTransitions = true

// Service worker, registered from here rather than from an inline <script> in
// the layout: an inline module carries a per-request CSP nonce, and when Turbo
// renders a page in place it re-runs the fetched page's head scripts against
// the current document's policy, whose nonce belongs to a different request —
// so the browser blocked it. This module loads once per full document, which is
// also exactly how often a service worker needs registering.
const serviceWorkerPath = document.body?.dataset.serviceWorkerPath
if (serviceWorkerPath && "serviceWorker" in navigator) {
  navigator.serviceWorker.register(serviceWorkerPath, { updateViaCache: "none" })
    .then((registration) => console.log("Service Worker registered with scope:", registration.scope))
    .catch((error) => console.log("Service Worker registration failed:", error))
}

// Custom Turbo Stream Actions
Turbo.StreamActions.redirect = function() {
  const url = this.getAttribute("url") || this.getAttribute("href")
  if (url) {
    // 🌌 Hard Warp: Mask the entire page immediately to prevent 'context flash'
    // and bypass Turbo's snapshot/history engine for a direct jump.
    document.documentElement.style.backgroundColor = "#08080c"
    document.body.style.transition = "opacity 0.05s ease-out"
    document.body.style.opacity = "0"

    // Hard native redirect to ensure the old page context is completely dumped
    window.location.replace(url)
  }
}

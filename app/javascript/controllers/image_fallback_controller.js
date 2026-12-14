import { Controller } from "@hotwired/stimulus"

// Every image here comes from Active Storage, and a photo can be purged after a page
// was cached — an older tab, a Turbo page-cache snapshot, a report open while someone
// removed the photo. The file then 404s and the browser draws a broken icon in the
// middle of the report. This swaps in a neutral tile instead.
//
// `error` does not bubble, so the listener is added in the capture phase for the whole
// document: one controller on <body> covers every image, including ones Turbo renders
// later. The placeholder is a data: URI, which `img-src` already allows.
const PLACEHOLDER = "data:image/svg+xml;charset=utf-8," + encodeURIComponent(
  `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" width="64" height="64">
     <rect width="64" height="64" fill="#F3F4F8"/>
     <g fill="none" stroke="#6B7280" stroke-width="2" stroke-linecap="round">
       <rect x="14" y="18" width="36" height="28" rx="3"/>
       <path d="M14 38l9-9 7 7 6-6 14 14"/>
       <circle cx="42" cy="26" r="3"/>
       <path d="M16 50l32-32" stroke="#B91C1C"/>
     </g>
   </svg>`
)

export default class extends Controller {
  connect() {
    this.onError = (event) => this.failed(event.target)
    document.addEventListener("error", this.onError, true)
  }

  disconnect() {
    document.removeEventListener("error", this.onError, true)
  }

  failed(target) {
    if (!(target instanceof HTMLImageElement)) return
    if (target.dataset.fallbackApplied === "true") return

    target.dataset.fallbackApplied = "true"
    target.classList.add("bg-surface-2")
    target.src = PLACEHOLDER
    target.alt = "Image unavailable"
  }
}

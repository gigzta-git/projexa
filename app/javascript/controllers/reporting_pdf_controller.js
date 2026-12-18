import { Controller } from "@hotwired/stimulus"

// Keeps the "Open Cash flow PDF" link in sync with the Reporting page: checked
// graph options are sent as charts[] and the current graph timeframe (range or
// from/to) is carried along, so the PDF includes the graph as currently shown.
export default class extends Controller {
  static targets = ["link", "chart"]

  connect() {
    this.boundUpdate = this.update.bind(this)
    document.addEventListener("turbo:frame-render", this.boundUpdate)
    document.addEventListener("turbo:load", this.boundUpdate)
    this.update()
  }

  disconnect() {
    document.removeEventListener("turbo:frame-render", this.boundUpdate)
    document.removeEventListener("turbo:load", this.boundUpdate)
  }

  update() {
    if (!this.hasLinkTarget) return

    const link = this.linkTarget
    const base = link.dataset.reportingPdfBaseHref || link.href.split("?")[0]
    const url = new URL(base, window.location.origin)
    const current = new URLSearchParams(window.location.search)

    for (const key of ["range", "from", "to"]) {
      const value = current.get(key)
      if (value) url.searchParams.set(key, value)
    }
    this.chartTargets
      .filter((checkbox) => checkbox.checked)
      .forEach((checkbox) => url.searchParams.append("charts[]", checkbox.value))

    link.href = url.pathname + url.search
  }
}

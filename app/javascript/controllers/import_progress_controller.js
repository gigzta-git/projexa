import { Controller } from "@hotwired/stimulus"

// Import feedback. Reading the workbook and the programme takes a few seconds, and
// until the reply comes back the browser shows nothing at all, so the page looks
// stuck. The moment the form is submitted, the button locks and a progress bar
// appears inside the Import panel — no waiting on the server to say it is working.
//
// The bar is indeterminate: the request returns one response, not a percentage.
export default class extends Controller {
  static targets = ["panel", "submit"]
  static values = { busyLabel: { type: String, default: "Importing…" } }

  connect() {
    this.idleLabel = this.hasSubmitTarget ? this.submitTarget.value : null
    this.busy = false
    this.reset()

    // Any of these means the request is over — cleared, or failed before it left.
    this.boundReset = this.reset.bind(this)
    document.addEventListener("turbo:fetch-request-error", this.boundReset)
    window.addEventListener("pageshow", this.boundReset)
    this.element.addEventListener("turbo:submit-end", this.boundReset)
    this.element.addEventListener("turbo:before-cache", this.boundReset)
  }

  disconnect() {
    document.removeEventListener("turbo:fetch-request-error", this.boundReset)
    window.removeEventListener("pageshow", this.boundReset)
    this.element.removeEventListener("turbo:submit-end", this.boundReset)
    this.element.removeEventListener("turbo:before-cache", this.boundReset)
  }

  submit(event) {
    if (this.busy) {
      // The button is disabled, but a queued or scripted submit must not import twice.
      event.preventDefault()
      return
    }

    this.lock()
  }

  lock() {
    this.busy = true
    if (this.hasPanelTarget) this.panelTarget.classList.remove("hidden")
    if (this.hasSubmitTarget) {
      this.submitTarget.disabled = true
      this.submitTarget.value = this.busyLabelValue
    }
  }

  reset() {
    this.busy = false
    if (this.hasPanelTarget) this.panelTarget.classList.add("hidden")
    if (this.hasSubmitTarget) {
      this.submitTarget.disabled = false
      if (this.idleLabel !== null) this.submitTarget.value = this.idleLabel
    }
  }
}

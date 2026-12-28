import { Controller } from "@hotwired/stimulus"

// Keeps the destructive submit disabled until the typed confirmation matches the
// exact cash flow name shown on the page.
export default class extends Controller {
  static targets = ["input", "submit"]
  static values = { name: String }

  connect() {
    this.refresh()
  }

  refresh() {
    if (!this.hasInputTarget || !this.hasSubmitTarget) return
    this.submitTarget.disabled = this.inputTarget.value !== this.nameValue
  }
}

import { Controller } from "@hotwired/stimulus"

// Opens/closes a details element elsewhere in the page (e.g. the inline Add
// activity form at the top of an expanded trade).
export default class extends Controller {
  static values = { id: String, closeId: String }

  toggle() {
    const details = document.getElementById(this.idValue)
    if (!details) return

    details.open = !details.open
    const expanded = details.open ? "true" : "false"
    this.element.setAttribute("aria-expanded", expanded)
    document.querySelectorAll("[data-details-toggle-id-value]").forEach((button) => {
      if (button.dataset.detailsToggleIdValue === this.idValue) {
        button.setAttribute("aria-expanded", expanded)
      }
    })
    if (details.open) {
      if (this.hasCloseIdValue && this.closeIdValue) {
        const other = document.getElementById(this.closeIdValue)
        if (other) other.open = false
        document.querySelectorAll("[data-details-toggle-id-value]").forEach((button) => {
          if (button.dataset.detailsToggleIdValue === this.closeIdValue) {
            button.setAttribute("aria-expanded", "false")
          }
        })
      }
      const field = details.querySelector("input:not([type='hidden']), select, textarea")
      if (field) field.focus({ preventScroll: true })
    }
  }
}

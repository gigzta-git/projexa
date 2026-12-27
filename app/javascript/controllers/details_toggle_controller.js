import { Controller } from "@hotwired/stimulus"

// Opens/closes a details element elsewhere in the page (e.g. the inline Add
// activity form at the top of an expanded trade).
export default class extends Controller {
  static values = { id: String }

  toggle() {
    const details = document.getElementById(this.idValue)
    if (!details) return

    details.open = !details.open
    this.element.setAttribute("aria-expanded", details.open ? "true" : "false")
    if (details.open) {
      const field = details.querySelector("input:not([type='hidden']), select, textarea")
      if (field) field.focus({ preventScroll: true })
    }
  }
}

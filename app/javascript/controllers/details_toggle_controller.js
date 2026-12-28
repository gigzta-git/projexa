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
      this.revealEnclosingPanel(details)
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

  revealEnclosingPanel(details) {
    const panelRow = details.closest("tr[data-disclosure-id]")
    if (!panelRow) return
    const id = panelRow.dataset.disclosureId
    document.querySelectorAll("[data-disclosure-target='panel']").forEach((row) => {
      if (row.dataset.disclosureId === id) row.hidden = false
    })
    document.querySelectorAll("[data-disclosure-id]").forEach((button) => {
      if (button.dataset.disclosureId === id && button.dataset.action?.includes("disclosure#toggle")) {
        button.setAttribute("aria-expanded", "true")
        const caret = button.querySelector("svg")
        if (caret) caret.classList.add("rotate-90")
      }
    })
  }
}

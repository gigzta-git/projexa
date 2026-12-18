import { Controller } from "@hotwired/stimulus"

// Expands a detail row underneath a table row (currently a trade's activities).
// The row stays in the table and is just hidden/shown, so column widths and
// surrounding markup don't move.
export default class extends Controller {
  static targets = ["panel"]

  toggle(event) {
    const button = event.currentTarget
    const id = button.dataset.disclosureId
    const panel = this.panelTargets.find((candidate) => candidate.dataset.disclosureId === id)
    if (!panel) return

    const opening = panel.hidden
    panel.hidden = !opening
    button.setAttribute("aria-expanded", String(opening))
    const openLabel = button.dataset.disclosureLabelOpen
    const closedLabel = button.dataset.disclosureLabelClosed
    if (openLabel && closedLabel) {
      button.setAttribute("aria-label", opening ? openLabel : closedLabel)
    }
    const icon = button.querySelector("svg")
    if (icon) icon.classList.toggle("rotate-90", opening)
  }
}

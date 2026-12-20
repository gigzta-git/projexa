import { Controller } from "@hotwired/stimulus"

// Expands a detail row underneath a table row (currently a trade's activities).
// The row stays in the table and is just hidden/shown, so column widths and
// surrounding markup don't move. When a persist key is supplied, the open rows
// are remembered for the browser session, so returning to the list restores them.
export default class extends Controller {
  static targets = ["panel"]
  static values = { persistKey: String }

  connect() {
    this.restore()
  }

  toggle(event) {
    this.toggleButton(event.currentTarget)
  }

  toggleRow(event) {
    if (event.target.closest && event.target.closest("a, button, input, select, textarea, label")) return
    const button = this.buttons.find((candidate) => String(candidate.dataset.disclosureId) === String(event.currentTarget.dataset.disclosureId))
    if (button) this.toggleButton(button)
  }

  toggleButton(button) {
    const id = button.dataset.disclosureId
    const panel = this.panelTargets.find((candidate) => candidate.dataset.disclosureId === id)
    if (!panel) return

    const opening = panel.hidden
    this.apply(button, panel, opening)
    this.save()
    this.element.dispatchEvent(new CustomEvent("disclosure:toggled", { bubbles: true }))
  }

  setAll(opening) {
    this.buttons.forEach((button) => {
      const panel = this.panelTargets.find((candidate) => candidate.dataset.disclosureId === button.dataset.disclosureId)
      if (panel) this.apply(button, panel, opening)
    })
    this.save()
  }

  apply(button, panel, opening) {
    panel.hidden = !opening
    button.setAttribute("aria-expanded", String(opening))
    const openLabel = button.dataset.disclosureLabelOpen
    const closedLabel = button.dataset.disclosureLabelClosed
    if (openLabel && closedLabel) {
      button.setAttribute("aria-label", opening ? openLabel : closedLabel)
    }
    const icon = button.querySelector("svg")
    if (icon) icon.classList.toggle("rotate-90", opening)
    if (button.classList.contains("project-cash-flows-toggle")) {
      const row = button.closest("tr")
      if (row) row.classList.toggle("project-row-expanded", opening)
    }
  }

  restore() {
    if (!this.hasPersistKeyValue) return
    const openIds = this.storedIds()
    if (!openIds) return
    let changed = false
    this.buttons.forEach((button) => {
      const panel = this.panelTargets.find((candidate) => candidate.dataset.disclosureId === button.dataset.disclosureId)
      if (panel) {
        this.apply(button, panel, openIds.includes(String(button.dataset.disclosureId)))
        changed = true
      }
    })
    if (changed) this.element.dispatchEvent(new CustomEvent("disclosure:toggled", { bubbles: true }))
  }

  save() {
    if (!this.hasPersistKeyValue) return
    const openIds = this.buttons
      .filter((button) => button.getAttribute("aria-expanded") === "true")
      .map((button) => String(button.dataset.disclosureId))
    try {
      sessionStorage.setItem(this.storageKey, JSON.stringify(openIds))
    } catch (_error) {
      // Storage can be unavailable (private mode); expansion still works for this page view.
    }
  }

  storedIds() {
    try {
      const raw = sessionStorage.getItem(this.storageKey)
      if (raw === null) return null
      const parsed = JSON.parse(raw)
      return Array.isArray(parsed) ? parsed.map(String) : null
    } catch (_error) {
      return null
    }
  }

  get storageKey() {
    return `projexa:${this.persistKeyValue}`
  }

  get buttons() {
    return Array.from(this.element.querySelectorAll("button[data-disclosure-id]"))
  }
}

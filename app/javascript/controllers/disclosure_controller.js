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

  panelsFor(id) {
    return this.panelTargets.filter((candidate) => String(candidate.dataset.disclosureId) === String(id))
  }

  toggleButton(button) {
    const panels = this.panelsFor(button.dataset.disclosureId)
    if (!panels.length) return

    const opening = panels[0].hidden
    panels.forEach((panel) => this.apply(button, panel, opening))
    this.save()
    this.element.dispatchEvent(new CustomEvent("disclosure:toggled", { bubbles: true }))
  }

  setAll(opening) {
    this.buttons.forEach((button) => {
      this.panelsFor(button.dataset.disclosureId).forEach((panel) => this.apply(button, panel, opening))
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
    const storedIds = this.storedIds()
    if (!storedIds) {
      this.save()
      return
    }
    // Keep panels the server deliberately opened (e.g. after adding an activity).
    const serverOpen = this.panelTargets
      .filter((panel) => !panel.hidden)
      .map((panel) => String(panel.dataset.disclosureId))
    const openIds = Array.from(new Set([...storedIds, ...serverOpen]))
    let changed = false
    this.buttons.forEach((button) => {
      const panels = this.panelsFor(button.dataset.disclosureId)
      if (panels.length) {
        const open = openIds.includes(String(button.dataset.disclosureId))
        panels.forEach((panel) => this.apply(button, panel, open))
        changed = true
      }
    })
    this.save()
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

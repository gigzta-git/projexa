import { Controller } from "@hotwired/stimulus"

// Opens every discipline accordion at once — and closes them again. The label
// follows the state, including when single disciplines are opened or closed by hand.
// When a persist key is supplied, the open disciplines are remembered for the
// browser session, so returning to the list restores them.
export default class extends Controller {
  static targets = ["button"]
  static values = { persistKey: String }

  connect() {
    this.onToggle = () => { this.save(); this.updateLabel() }
    this.details.forEach((details) => details.addEventListener("toggle", this.onToggle))
    this.element.addEventListener("disclosure:toggled", this.onToggle)
    this.restore()
    this.updateLabel()
  }

  disconnect() {
    this.details.forEach((details) => details.removeEventListener("toggle", this.onToggle))
    this.element.removeEventListener("disclosure:toggled", this.onToggle)
  }

  toggle() {
    const open = !this.allOpen()
    this.details.forEach((details) => { details.open = open })
    this.disclosureControllers.forEach((controller) => controller.setAll(open))
    this.save()
    this.updateLabel()
  }

  restore() {
    if (!this.hasPersistKeyValue) return
    const openIds = this.storedIds()
    if (!openIds) return
    this.details.forEach((details) => {
      details.open = openIds.includes(String(details.dataset.disciplineId))
    })
  }

  save() {
    if (!this.hasPersistKeyValue) return
    const openIds = this.details
      .filter((details) => details.open)
      .map((details) => String(details.dataset.disciplineId))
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

  get details() {
    return Array.from(this.element.querySelectorAll("details"))
  }

  allOpen() {
    const panelsOpen = this.disclosureButtons.every((button) => button.getAttribute("aria-expanded") === "true")
    return this.details.length > 0 && this.details.every((details) => details.open) && panelsOpen
  }

  get disclosureButtons() {
    return Array.from(this.element.querySelectorAll("button[data-disclosure-id]"))
  }

  get disclosureControllers() {
    return Array.from(this.element.querySelectorAll('[data-controller~="disclosure"]'))
      .map((element) => this.application.getControllerForElementAndIdentifier(element, "disclosure"))
      .filter(Boolean)
  }

  updateLabel() {
    if (!this.hasButtonTarget) return
    const open = this.allOpen()
    this.buttonTarget.textContent = open ? "Collapse all" : "Expand all"
    this.buttonTarget.setAttribute("aria-expanded", String(open))
  }
}

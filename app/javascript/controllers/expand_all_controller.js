import { Controller } from "@hotwired/stimulus"

// Opens every discipline accordion at once — and closes them again. The label
// follows the state, including when single disciplines are opened or closed by hand.
export default class extends Controller {
  static targets = ["button"]

  connect() {
    this.onToggle = () => this.updateLabel()
    this.details.forEach((details) => details.addEventListener("toggle", this.onToggle))
    this.updateLabel()
  }

  disconnect() {
    this.details.forEach((details) => details.removeEventListener("toggle", this.onToggle))
  }

  toggle() {
    const open = !this.allOpen()
    this.details.forEach((details) => { details.open = open })
    this.updateLabel()
  }

  get details() {
    return Array.from(this.element.querySelectorAll("details"))
  }

  allOpen() {
    return this.details.length > 0 && this.details.every((details) => details.open)
  }

  updateLabel() {
    if (!this.hasButtonTarget) return
    const open = this.allOpen()
    this.buttonTarget.textContent = open ? "Collapse all" : "Expand all"
    this.buttonTarget.setAttribute("aria-expanded", String(open))
  }
}

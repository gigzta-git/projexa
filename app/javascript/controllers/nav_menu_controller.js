import { Controller } from "@hotwired/stimulus"

// A navigation dropdown menu: the trigger opens a menu of links, outside clicks
// and Escape close it, and choosing a link closes it before the browser follows it.
export default class extends Controller {
  static targets = ["menu", "trigger"]

  connect() {
    this.openState = false
    this.closeOnOutside = this.closeOnOutside.bind(this)
    this.closeOnEscape = this.closeOnEscape.bind(this)
  }

  disconnect() {
    this.close()
  }

  toggle(event) {
    event.preventDefault()
    event.stopPropagation()
    if (this.openState) this.close()
    else this.open()
  }

  open() {
    if (this.openState) return
    this.openState = true
    this.menuTarget.classList.remove("hidden")
    this.triggerTarget.setAttribute("aria-expanded", "true")
    document.addEventListener("click", this.closeOnOutside)
    document.addEventListener("keydown", this.closeOnEscape)
  }

  close() {
    if (!this.openState) return
    this.openState = false
    this.menuTarget.classList.add("hidden")
    this.triggerTarget.setAttribute("aria-expanded", "false")
    document.removeEventListener("click", this.closeOnOutside)
    document.removeEventListener("keydown", this.closeOnEscape)
  }

  closeOnOutside(event) {
    if (!this.element.contains(event.target)) this.close()
  }

  closeOnEscape(event) {
    if (event.key !== "Escape") return
    this.close()
    this.triggerTarget.focus()
  }
}

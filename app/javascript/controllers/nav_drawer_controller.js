import { Controller } from "@hotwired/stimulus"

// A slide-out navigation drawer: opens from a hamburger button, locks page
// scroll, closes on the backdrop, Escape, the close button or a link, and closes
// cleanly.
export default class extends Controller {
  static targets = ["backdrop", "panel", "toggle"]

  connect() {
    this.openState = false
    this.closeOnEsc = this.closeOnEsc.bind(this)
    this.closeOnLink = (event) => {
      if (event.target.closest && event.target.closest("a")) this.close()
    }
    this.panelTarget.addEventListener("click", this.closeOnLink)
    this.desktopQuery = window.matchMedia("(min-width: 1024px)")
    this.closeOnDesktop = (event) => { if (event.matches) this.close() }
    this.desktopQuery.addEventListener("change", this.closeOnDesktop)
  }

  disconnect() {
    document.removeEventListener("keydown", this.closeOnEsc)
    document.body.classList.remove("overflow-hidden")
    if (this.hasPanelTarget) this.panelTarget.removeEventListener("click", this.closeOnLink)
    this.desktopQuery?.removeEventListener("change", this.closeOnDesktop)
  }

  open(event) {
    if (event) event.preventDefault()
    if (this.openState) return
    this.openState = true
    this.backdropTarget.classList.remove("hidden")
    document.body.classList.add("overflow-hidden")
    document.addEventListener("keydown", this.closeOnEsc)
    this.setExpanded(true)

    this.openFrame = requestAnimationFrame(() => {
      if (!this.openState) return
      this.backdropTarget.classList.remove("opacity-0")
      this.panelTarget.classList.remove("-translate-x-full")
      this.panelTarget.classList.remove("invisible")
    })
  }

  close(event) {
    if (event) event.preventDefault()
    if (!this.openState) return
    this.openState = false
    if (this.openFrame) {
      cancelAnimationFrame(this.openFrame)
      this.openFrame = null
    }
    this.backdropTarget.classList.add("hidden", "opacity-0")
    this.panelTarget.classList.add("-translate-x-full", "invisible")
    document.body.classList.remove("overflow-hidden")
    document.removeEventListener("keydown", this.closeOnEsc)
    this.setExpanded(false)
  }

  closeOnBackdrop(event) {
    if (event.target === this.backdropTarget) this.close(event)
  }

  closeOnEsc(event) {
    if (event.key === "Escape") this.close()
  }

  setExpanded(open) {
    this.toggleTargets.forEach((toggle) => toggle.setAttribute("aria-expanded", String(open)))
  }

}

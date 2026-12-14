import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["backdrop", "panel"]

  connect() {
    this.closeOnEsc = this.closeOnEsc.bind(this)
  }

  disconnect() {
    document.removeEventListener("keydown", this.closeOnEsc)
    document.body.classList.remove("overflow-hidden")
  }

  open() {
    this.backdropTarget.classList.remove("hidden")
    document.body.classList.add("overflow-hidden")
    document.addEventListener("keydown", this.closeOnEsc)

    requestAnimationFrame(() => {
      this.backdropTarget.classList.remove("opacity-0")
      this.panelTarget.classList.remove("-translate-x-full")
    })
  }

  close() {
    this.backdropTarget.classList.add("opacity-0")
    this.panelTarget.classList.add("-translate-x-full")
    document.body.classList.remove("overflow-hidden")
    document.removeEventListener("keydown", this.closeOnEsc)

    const done = () => {
      this.backdropTarget.classList.add("hidden")
      this.panelTarget.removeEventListener("transitionend", done)
    }
    this.panelTarget.addEventListener("transitionend", done)
  }

  closeOnBackdrop(event) {
    if (event.target === this.backdropTarget) this.close()
  }

  stopPropagation(event) {
    event.stopPropagation()
  }

  closeOnEsc(event) {
    if (event.key === "Escape") this.close()
  }
}

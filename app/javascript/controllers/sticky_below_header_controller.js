import { Controller } from "@hotwired/stimulus"

// Pins a sticky bar directly under the app header. The header's height changes
// by viewport (mobile nav row, wrapping, scrollbars), so measure it instead of
// relying on a hard-coded offset; keep it in sync on resize and layout changes.
export default class extends Controller {
  connect() {
    this.update = this.update.bind(this)
    this.header = document.querySelector("header")
    this.observer = new ResizeObserver(this.update)
    if (this.header) this.observer.observe(this.header)
    window.addEventListener("resize", this.update)
    this.update()
    requestAnimationFrame(this.update)
  }

  disconnect() {
    if (this.observer) this.observer.disconnect()
    window.removeEventListener("resize", this.update)
  }

  update() {
    if (!this.header) return
    this.element.style.top = `${this.header.getBoundingClientRect().height}px`
  }
}

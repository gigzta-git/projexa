import { Controller } from "@hotwired/stimulus"

// Keeps the Summary's preparing-data state on from the moment a side/mode link
// is clicked until the new Turbo Frame content has actually rendered. Turbo's
// own `busy` attribute clears as soon as the response headers arrive — before
// the large Summary HTML is parsed and swapped — so it can disappear while the
// old buttons are still on screen. This controller waits for `turbo:frame-render`.
export default class extends Controller {
  connect() {
    this.loading = false
    this.previousClasses = null
    this.boundClick = this.click.bind(this)
    this.boundFinish = this.finish.bind(this)
    this.boundError = this.error.bind(this)

    this.element.addEventListener("click", this.boundClick)
    this.element.addEventListener("turbo:frame-render", this.boundFinish)
    this.element.addEventListener("turbo:frame-load", this.boundFinish)
    this.element.addEventListener("turbo:frame-missing", this.boundError)
    document.addEventListener("turbo:fetch-request-error", this.boundError)
    this.finish()
  }

  disconnect() {
    this.element.removeEventListener("click", this.boundClick)
    this.element.removeEventListener("turbo:frame-render", this.boundFinish)
    this.element.removeEventListener("turbo:frame-load", this.boundFinish)
    this.element.removeEventListener("turbo:frame-missing", this.boundFinish)
    document.removeEventListener("turbo:fetch-request-error", this.boundError)
  }

  click(event) {
    const link = event.target.closest && event.target.closest("[data-summary-toggle]")
    if (!link || !this.element.contains(link)) return
    if (event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return

    if (this.loading) {
      event.preventDefault()
      return
    }
    this.start(link)
  }

  start(link) {
    this.loading = true
    this.previousClasses = new Map(
      this.toggleLinks.map((toggle) => [toggle, toggle.className])
    )
    this.markSelected(link)
    this.element.classList.add("summary-loading")
    this.element.setAttribute("aria-busy", "true")
  }

  // Flip the clicked side/mode button straight away (the request can be slow);
  // the frame response then swaps in the server-rendered active state.
  markSelected(link) {
    const group = link.closest("[data-summary-group]")
    if (!group) return
    this.toggleLinksFor(group).forEach((toggle) => {
      toggle.classList.remove("bg-accent", "text-on-dark")
      toggle.classList.add("text-muted", "hover:text-foreground")
    })
    link.classList.remove("text-muted", "hover:text-foreground")
    link.classList.add("bg-accent", "text-on-dark")
  }

  restoreSelection() {
    if (!this.previousClasses) return
    this.previousClasses.forEach((className, toggle) => {
      if (toggle.isConnected) toggle.className = className
    })
    this.previousClasses = null
  }

  error() {
    if (!this.loading) return
    this.restoreSelection()
    this.finish()
  }

  finish() {
    this.loading = false
    this.previousClasses = null
    this.element.classList.remove("summary-loading")
    this.element.removeAttribute("aria-busy")
  }

  get toggleLinks() {
    return Array.from(this.element.querySelectorAll("[data-summary-toggle]"))
  }

  toggleLinksFor(group) {
    return Array.from(group.querySelectorAll("[data-summary-toggle]"))
  }
}

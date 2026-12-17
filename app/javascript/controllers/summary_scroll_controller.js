import { Controller } from "@hotwired/stimulus"

// Opens the Summary grid at the current calendar month (or the next month the plan
// covers when today sits outside it), clear of the pinned Trade/Total columns.
export default class extends Controller {
  connect() {
    requestAnimationFrame(() => this.scrollToCurrentMonth())
  }

  scrollToCurrentMonth() {
    const target = this.element.querySelector("[data-current-month]") ||
      this.element.querySelector("[data-future-month]")
    if (!target) return

    const pinnedWidth = Array.from(this.element.querySelectorAll("[data-pinned-column]"))
      .reduce((width, cell) => width + cell.getBoundingClientRect().width, 0)
    const containerLeft = this.element.getBoundingClientRect().left
    const targetLeft = target.getBoundingClientRect().left - containerLeft + this.element.scrollLeft
    this.element.scrollLeft = Math.max(0, targetLeft - pinnedWidth)
  }
}

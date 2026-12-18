import { Controller } from "@hotwired/stimulus"

// Opens the Summary grid at the current calendar month (or the next month the plan
// covers when today sits outside it), clear of the pinned Trade/Total columns. When
// the side or amount/percentage toggle is clicked, the month the user is looking at
// is remembered and restored after the Turbo Frame swaps the page content in place.
// Anchoring on the month (not the raw scrollLeft) keeps the same month in view when
// switching Amounts <-> Percentage, where month columns change width.
export default class extends Controller {
  static targets = ["container"]

  connect() {
    const raw = sessionStorage.getItem(this.storageKey)
    const preserve = sessionStorage.getItem("summary-preserve-scroll")
    sessionStorage.removeItem("summary-preserve-scroll")

    if (raw !== null && preserve === "1") {
      sessionStorage.removeItem(this.storageKey)
      this.restoreSaved(raw)
    } else {
      requestAnimationFrame(() => this.scrollToCurrentMonth())
    }
  }

  rememberScroll() {
    const container = this.containerTarget
    const pinnedWidth = this.pinnedWidth(container)
    const boundary = container.getBoundingClientRect().left + pinnedWidth
    const headers = Array.from(container.querySelectorAll("[data-month]"))
    const anchorHeader = headers.find((header) => header.getBoundingClientRect().right > boundary + 1) ||
      headers[headers.length - 1]
    const anchor = anchorHeader ? {
      month: anchorHeader.dataset.month,
      offset: anchorHeader.getBoundingClientRect().left - boundary
    } : null

    sessionStorage.setItem(this.storageKey, JSON.stringify({ scrollLeft: container.scrollLeft, anchor }))
    sessionStorage.setItem("summary-preserve-scroll", "1")
  }

  restoreSaved(raw) {
    let saved
    try {
      saved = JSON.parse(raw)
    } catch {
      saved = null
    }

    if (saved && typeof saved === "object" && saved.anchor) {
      this.restoreAnchor(saved.anchor)
    } else if (saved && typeof saved === "object" && typeof saved.scrollLeft === "number") {
      this.containerTarget.scrollLeft = saved.scrollLeft
    } else if (!Number.isNaN(Number(raw))) {
      this.containerTarget.scrollLeft = Number(raw)
    }
  }

  restoreAnchor(anchor) {
    const container = this.containerTarget
    const header = container.querySelector(`[data-month="${anchor.month}"]`)
    if (!header) return

    const pinnedWidth = this.pinnedWidth(container)
    const headerLeft = header.getBoundingClientRect().left - container.getBoundingClientRect().left + container.scrollLeft
    container.scrollLeft = Math.max(0, headerLeft - pinnedWidth - anchor.offset)
  }

  scrollToCurrentMonth() {
    const container = this.containerTarget
    const target = container.querySelector("[data-current-month]") ||
      container.querySelector("[data-future-month]")
    if (!target) return

    const pinnedWidth = this.pinnedWidth(container)
    const containerLeft = container.getBoundingClientRect().left
    const targetLeft = target.getBoundingClientRect().left - containerLeft + container.scrollLeft
    container.scrollLeft = Math.max(0, targetLeft - pinnedWidth)
  }

  pinnedWidth(container) {
    if (window.matchMedia("(max-width: 767px)").matches) return 0
    return Array.from(container.querySelectorAll("[data-pinned-column]"))
      .reduce((width, cell) => width + cell.getBoundingClientRect().width, 0)
  }

  get storageKey() {
    return `summary-scroll:${window.location.pathname}`
  }
}

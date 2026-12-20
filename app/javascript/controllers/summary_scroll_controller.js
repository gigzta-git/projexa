import { Controller } from "@hotwired/stimulus"

const RETURN_PREFIX = "summary-return:"

function revealRow(container, row) {
  const containerRect = container.getBoundingClientRect()
  const rowRect = row.getBoundingClientRect()
  const header = container.querySelector("thead")
  const footer = container.querySelector("#summary-totals")
  const top = containerRect.top + (header ? header.getBoundingClientRect().height : 0)
  const bottom = containerRect.bottom - (footer ? footer.getBoundingClientRect().height : 0)

  if (rowRect.top < top) {
    container.scrollTop += rowRect.top - top
  } else if (rowRect.bottom > bottom) {
    container.scrollTop += rowRect.bottom - bottom
  }
}

// Restores the Summary grid and the trade row the user clicked before leaving
// for the trade page. Called from both the controller and Turbo/page events so
// cached history restorations are covered too.
function restoreSummaryReturn() {
  const key = `${RETURN_PREFIX}${window.location.pathname}`
  let raw
  try {
    raw = sessionStorage.getItem(key)
  } catch (_error) {
    return false
  }
  if (raw === null) return false

  const container = document.querySelector('[data-summary-scroll-target="container"]')
  if (!container) return false

  let state = null
  try {
    sessionStorage.removeItem(key)
    state = JSON.parse(raw)
  } catch (_error) {
    return false
  }
  if (!state || typeof state !== "object") return false

  const apply = () => {
    if (!container.isConnected) return
    container.scrollLeft = Number(state.scrollLeft) || 0
    container.scrollTop = Number(state.scrollTop) || 0
    if (typeof state.windowScrollY === "number") window.scrollTo({ top: state.windowScrollY })
    const row = state.rowId ? container.querySelector(`#${CSS.escape(state.rowId)}`) : null
    if (row) revealRow(container, row)
  }

  requestAnimationFrame(apply)
  setTimeout(apply, 100)
  setTimeout(apply, 300)
  return true
}

document.addEventListener("turbo:load", restoreSummaryReturn)
window.addEventListener("pageshow", restoreSummaryReturn)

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
    } else if (!restoreSummaryReturn()) {
      requestAnimationFrame(() => this.scrollToCurrentMonth())
    }
  }

  // Remember the row and scroll position when leaving for a trade page, so the
  // browser/back button returns to the same row in the Summary grid.
  rememberReturn(event) {
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey || (event.button ?? 0) !== 0) return
    const link = event.currentTarget.closest("a") || (event.target.closest && event.target.closest("a"))
    const row = (link && link.closest("tr")) || (event.target.closest && event.target.closest("tr"))
    const tradeId = link && link.dataset.summaryTradeId
    const rowId = (row && row.id) || (tradeId ? `summary-trade-${tradeId}` : null)
    if (!rowId || !this.hasContainerTarget) return

    try {
      sessionStorage.setItem(`${RETURN_PREFIX}${window.location.pathname}`, JSON.stringify({
        rowId,
        scrollLeft: this.containerTarget.scrollLeft,
        scrollTop: this.containerTarget.scrollTop,
        windowScrollY: window.scrollY
      }))
    } catch (_error) {
      // Storage can be unavailable (private mode); the page still navigates normally.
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

import { Controller } from "@hotwired/stimulus"

// One editable cell in the Summary grid: click the value to open a small amount
// or percentage input, Enter or blur saves it through Turbo, Escape cancels.
// Invalid values stay in the editor with an inline error and are never submitted.
export default class extends Controller {
  static targets = ["container", "display", "form", "input", "refocus", "error"]

  connect() {
    this.submitting = false
    this.original = this.inputTarget.value

    // After an Enter-save the server replaces just this row and marks the edited
    // cell; put keyboard focus back on it without moving the scroll position.
    if (this.element.dataset.inlineCellFocus === "true") {
      delete this.element.dataset.inlineCellFocus
      this.displayTarget.focus({ preventScroll: true })
    }
  }

  edit() {
    this.clearError()
    this.displayTarget.classList.add("hidden")
    this.formTarget.classList.remove("hidden")
    this.formTarget.classList.add("flex")
    this.containerTarget.classList.add("inline-cell-editing")
    this.inputTarget.focus()
    this.inputTarget.select()
  }

  keydown(event) {
    if (event.key === "Enter") {
      event.preventDefault()
      this.save(true)
    } else if (event.key === "Escape") {
      event.preventDefault()
      this.cancel()
    }
  }

  input() {
    this.clearError()
  }

  blur() {
    this.save(false)
  }

  save(refocus) {
    if (this.submitting || this.formTarget.classList.contains("hidden")) return
    if (this.inputTarget.value.trim() === this.original.trim()) {
      this.cancel()
      return
    }

    const error = this.validationError(this.inputTarget.value)
    if (error) {
      this.showError(error)
      return
    }

    this.clearError()
    this.submitting = true
    if (this.hasRefocusTarget) this.refocusTarget.value = refocus ? "1" : ""
    this.formTarget.addEventListener("turbo:submit-end", () => { this.submitting = false }, { once: true })
    // Close the editor first so the cell visibly deselects the moment you leave;
    // the Turbo Stream then swaps in the saved value (highlighted).
    this.close()
    this.formTarget.requestSubmit()
  }

  validationError(value) {
    const trimmed = value.trim()
    if (trimmed === "") return null

    if (this.mode === "percent") {
      const match = trimmed.match(/^(\d+(?:\.\d+)?)\s*%?$/)
      if (!match) return "Enter a valid percentage such as 12.5 or 12.5%."
      const percentage = Number(match[1])
      if (!Number.isFinite(percentage) || percentage < 0 || percentage > 100) {
        return "Enter a percentage between 0 and 100."
      }
      const total = Number(this.element.dataset.inlineCellSideTotalCents)
      const cap = Number(this.element.dataset.inlineCellCapCents)
      if (Number.isFinite(total) && total <= 0 && percentage > 0) {
        return "The remaining uncertified forecast is zero — a percentage cannot be applied."
      }
      if (Number.isFinite(total) && Number.isFinite(cap) &&
          Math.round(percentage * total / 100) > cap) {
        return "This percentage would exceed the trade's total."
      }
      return null
    }

    if (!/^(?:\d+|\d{1,3}(?:,\d{3})+)(?:\.\d{1,2})?$/.test(trimmed)) {
      return "Enter a valid amount such as 140,000 or 140,000.50."
    }
    const cap = Number(this.element.dataset.inlineCellCapCents)
    const amountCents = Math.round(Number(trimmed.replace(/,/g, "")) * 100)
    if (Number.isFinite(cap) && amountCents > cap) {
      return "This amount would exceed the trade's total."
    }
    return null
  }

  showError(message) {
    if (!this.hasErrorTarget) return
    this.errorTarget.textContent = message
    this.errorTarget.classList.remove("hidden")
    this.containerTarget.classList.add("inline-cell-invalid")
  }

  clearError() {
    if (this.hasErrorTarget) {
      this.errorTarget.textContent = ""
      this.errorTarget.classList.add("hidden")
    }
    this.containerTarget.classList.remove("inline-cell-invalid")
  }

  cancel() {
    this.inputTarget.value = this.original
    this.close()
  }

  close() {
    this.clearError()
    this.formTarget.classList.add("hidden")
    this.formTarget.classList.remove("flex")
    this.displayTarget.classList.remove("hidden")
    this.containerTarget.classList.remove("inline-cell-editing")
    this.inputTarget.blur()
  }

  get mode() {
    const field = this.element.querySelector("input[name='mode']")
    return field && field.value === "percent" ? "percent" : "amount"
  }
}

import { Controller } from "@hotwired/stimulus"

// One editable cell in the Summary grid: click the value to open a small amount
// input, Enter or blur saves it through Turbo, Escape cancels. Leaving the cell
// always closes it (deselects) straight away, whether or not the value changed.
export default class extends Controller {
  static targets = ["container", "display", "form", "input", "refocus"]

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

  blur() {
    this.save(false)
  }

  save(refocus) {
    if (this.submitting || this.formTarget.classList.contains("hidden")) return
    if (this.inputTarget.value.trim() === this.original.trim()) {
      this.cancel()
      return
    }

    this.submitting = true
    if (this.hasRefocusTarget) this.refocusTarget.value = refocus ? "1" : ""
    this.formTarget.addEventListener("turbo:submit-end", () => { this.submitting = false }, { once: true })
    // Close the editor first so the cell visibly deselects the moment you leave;
    // the Turbo Stream then swaps in the saved value (highlighted).
    this.close()
    this.formTarget.requestSubmit()
  }

  cancel() {
    this.inputTarget.value = this.original
    this.close()
  }

  close() {
    this.formTarget.classList.add("hidden")
    this.formTarget.classList.remove("flex")
    this.displayTarget.classList.remove("hidden")
    this.containerTarget.classList.remove("inline-cell-editing")
    this.inputTarget.blur()
  }
}

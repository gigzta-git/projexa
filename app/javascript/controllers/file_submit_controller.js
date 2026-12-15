import { Controller } from "@hotwired/stimulus"

// A file-upload form's submit button stays disabled until at least one file is
// chosen: pressing it with nothing selected can only come back as an error.
export default class extends Controller {
  static targets = ["input", "submit"]

  connect() {
    this.refresh()
  }

  refresh() {
    const ready = this.inputTargets.some((input) => input.files && input.files.length > 0)
    this.submitTargets.forEach((button) => { button.disabled = !ready })
  }
}

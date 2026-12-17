import { Controller } from "@hotwired/stimulus"

// A file-upload form's submit button stays disabled until at least one file is
// chosen, and each picker shows the chosen filename beside its Choose button.
export default class extends Controller {
  static targets = ["input", "submit", "filename"]

  connect() {
    this.refresh()
  }

  refresh() {
    const ready = this.inputTargets.some((input) => input.files && input.files.length > 0)
    this.submitTargets.forEach((button) => { button.disabled = !ready })

    this.inputTargets.forEach((input, index) => {
      const display = this.filenameTargets[index]
      if (!display) return

      const files = input.files ? Array.from(input.files) : []
      const chosen = files.length > 0
      display.textContent = chosen ? files.map((file) => file.name).join(", ") : "No file chosen"
      display.classList.toggle("text-foreground", chosen)
      display.classList.toggle("font-medium", chosen)
      display.classList.toggle("text-muted", !chosen)
    })
  }
}

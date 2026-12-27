import { Controller } from "@hotwired/stimulus"

// Submits its form when a field changes (inline date editing on activity rows).
export default class extends Controller {
  submit() {
    if (this.element.requestSubmit) {
      this.element.requestSubmit()
    } else {
      this.element.submit()
    }
  }
}

import { Controller } from "@hotwired/stimulus"

// "Back" buttons: go back in history, falling back to the href when the page was
// opened directly (there is nothing to go back to).
export default class extends Controller {
  back(event) {
    if (window.history.length > 1) {
      event.preventDefault()
      window.history.back()
    }
  }
}

import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
    static targets = ["container"]
    static values = { timeout: Number }

    connect() {
        // Slide in
        requestAnimationFrame(() => {
            this.containerTarget.classList.remove("opacity-0", "translate-y-4")
            this.containerTarget.classList.add("opacity-100", "translate-y-0")
        })

        // Auto fade out after specified timeout (default 5s if not provided)
        const timeout = this.hasTimeoutValue ? this.timeoutValue : 5000
        this.timer = setTimeout(() => this.hide(), timeout)
    }

    hide() {
        if (this.timer) clearTimeout(this.timer)
        this.containerTarget.classList.add("opacity-0", "translate-y-4")
        setTimeout(() => this.element.remove(), 500)
    }
}

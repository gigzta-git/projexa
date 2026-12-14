// app/javascript/controllers/spinner_controller.js
import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
    startTime = null
    showTimeout = null
    minDisplayTime = 300  // Once shown, keep visible for at least 300ms
    showDelay = 200       // Only show spinner if request takes longer than 200ms

    connect() {
        // Ensure hidden on load/re-connect (e.g. after a Turbo visit replaced the body)
        this.element.classList.add('hidden')
        this.startTime = null
        if (this.showTimeout) clearTimeout(this.showTimeout)

        this.boundHandleStart = this.handleStart.bind(this)
        this.boundHandleStop = this.handleStop.bind(this)
        this.boundHandleSubmitStart = this.handleSubmitStart.bind(this)

        document.addEventListener('turbo:before-fetch-request', this.boundHandleStart)
        document.addEventListener('turbo:render', this.boundHandleStop)
        document.addEventListener('turbo:load', this.boundHandleStop)
        document.addEventListener('turbo:frame-load', this.boundHandleStop)
        document.addEventListener('turbo:fetch-request-error', this.boundHandleStop)
        document.addEventListener('turbo:submit-start', this.boundHandleSubmitStart)
        document.addEventListener('turbo:submit-end', this.boundHandleStop)
    }

    disconnect() {
        if (this.showTimeout) {
            clearTimeout(this.showTimeout)
        }
        document.removeEventListener('turbo:before-fetch-request', this.boundHandleStart)
        document.removeEventListener('turbo:render', this.boundHandleStop)
        document.removeEventListener('turbo:load', this.boundHandleStop)
        document.removeEventListener('turbo:frame-load', this.boundHandleStop)
        document.removeEventListener('turbo:fetch-request-error', this.boundHandleStop)
        document.removeEventListener('turbo:submit-start', this.boundHandleSubmitStart)
        document.removeEventListener('turbo:submit-end', this.boundHandleStop)
    }

    handleStart(event) {
        // Don't show overlay spinner for Turbo Frame requests (like infinite scroll)
        // We check both the tagName of the target and the Turbo-Frame header
        const isFrame = event.target.tagName === 'TURBO-FRAME' ||
            (event.detail && event.detail.fetchOptions && event.detail.fetchOptions.headers['Turbo-Frame'])

        if (isFrame) {
            return
        }

        // Clear any existing timer to prevent orphans
        if (this.showTimeout) {
            clearTimeout(this.showTimeout)
            this.showTimeout = null
        }

        this.startTime = Date.now()

        // Only show spinner if request takes longer than showDelay
        this.showTimeout = setTimeout(() => {
            this.element.classList.remove('hidden')
        }, this.showDelay)
    }

    handleSubmitStart() {
        // Clear any existing timer to prevent orphans
        if (this.showTimeout) {
            clearTimeout(this.showTimeout)
            this.showTimeout = null
        }

        this.startTime = Date.now()

        // Only show spinner if request takes longer than showDelay
        this.showTimeout = setTimeout(() => {
            this.element.classList.remove('hidden')
        }, this.showDelay)
    }

    handleStop() {
        // Cancel the delayed show if request finished quickly
        if (this.showTimeout) {
            clearTimeout(this.showTimeout)
            this.showTimeout = null
        }

        // Force hide immediately
        this.element.classList.add('hidden')
        this.startTime = null
    }
}
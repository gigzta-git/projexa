import { Controller } from "@hotwired/stimulus"

// The landing product tour: auto-advances through the DoshDeck screens, pauses
// while hovered or focused, and lets the visitor jump to any frame using the dots.
export default class extends Controller {
  static targets = ["slide", "dot"]
  static values = { interval: { type: Number, default: 6000 } }

  connect() {
    this.currentIndex = Math.max(0, this.slideTargets.findIndex((slide) => slide.classList.contains("is-active")))
    this.reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)")
    this.hovering = false
    this.show(this.currentIndex)
    if (!this.reducedMotion.matches) this.start()
    this.boundVisibility = () => { document.hidden ? this.stop() : this.resume() }
    document.addEventListener("visibilitychange", this.boundVisibility)
  }

  disconnect() {
    this.stop()
    this.clearResumeTimer()
    document.removeEventListener("visibilitychange", this.boundVisibility)
  }

  start() {
    this.stop()
    if (this.reducedMotion?.matches) return
    this.timer = window.setInterval(() => this.show((this.currentIndex + 1) % this.slideTargets.length), this.intervalValue)
  }

  stop() {
    if (this.timer) {
      clearInterval(this.timer)
      this.timer = null
    }
  }

  pause() {
    this.hovering = true
    this.clearResumeTimer()
    this.stop()
  }

  resume() {
    this.hovering = false
    if (this.reducedMotion?.matches) return
    if (this.element.contains(document.activeElement)) return
    this.start()
  }

  select(event) {
    const index = Number(event.currentTarget.dataset.landingDemoIndex)
    this.show(index)
    this.stop()
    this.clearResumeTimer()
    this.resumeTimer = window.setTimeout(() => this.resume(), 12000)
  }

  keydown(event) {
    const keys = ["ArrowRight", "ArrowLeft", "Home", "End"]
    if (!keys.includes(event.key)) return
    event.preventDefault()
    const count = this.dotTargets.length
    const current = this.dotTargets.indexOf(event.currentTarget)
    let next = current
    if (event.key === "ArrowRight") next = (current + 1) % count
    if (event.key === "ArrowLeft") next = (current - 1 + count) % count
    if (event.key === "Home") next = 0
    if (event.key === "End") next = count - 1
    this.selectAt(next)
    this.dotTargets[next]?.focus()
  }

  selectAt(index) {
    this.show(index)
    this.stop()
    this.clearResumeTimer()
  }

  show(index) {
    const count = this.slideTargets.length
    if (count === 0) return
    this.currentIndex = (index + count) % count
    this.slideTargets.forEach((slide, slideIndex) => {
      const active = slideIndex === this.currentIndex
      slide.classList.toggle("is-active", active)
      slide.setAttribute("aria-hidden", String(!active))
    })
    this.dotTargets.forEach((dot, dotIndex) => {
      const active = dotIndex === this.currentIndex
      dot.classList.toggle("is-active", active)
      dot.setAttribute("aria-selected", String(active))
      dot.tabIndex = active ? 0 : -1
    })
  }

  clearResumeTimer() {
    if (this.resumeTimer) {
      clearTimeout(this.resumeTimer)
      this.resumeTimer = null
    }
  }
}

import { Controller } from "@hotwired/stimulus"

// Zooms the Gantt timeline: each step changes the width of a month column so more
// or fewer months fit in view, and Fit squeezes the whole timeframe into the card.
export default class extends Controller {
  static targets = ["scroll", "track", "label", "out", "in", "fit"]
  static values = {
    months: Number,
    monthWidth: Number,
    tradeWidth: Number
  }

  connect() {
    this.levels = [24, 36, 52, 76, 104]
    this.index = Math.max(0, this.levels.indexOf(this.monthWidthValue))
    if (this.levels[this.index] !== this.monthWidthValue) {
      this.levels.push(this.monthWidthValue)
      this.levels.sort((a, b) => a - b)
      this.index = this.levels.indexOf(this.monthWidthValue)
    }
    this.fitted = false
    this.apply()
  }

  zoomOut() {
    this.fitted = false
    this.index = Math.max(0, this.index - 1)
    this.apply()
  }

  zoomIn() {
    this.fitted = false
    this.index = Math.min(this.levels.length - 1, this.index + 1)
    this.apply()
  }

  fit() {
    this.fitted = true
    this.apply()
  }

  apply() {
    if (this.fitted) {
      this.trackTarget.style.minWidth = "100%"
      this.setLabel("Fit")
    } else {
      const width = this.tradeWidthValue + this.monthsValue * this.levels[this.index]
      this.trackTarget.style.minWidth = `${width}px`
      const percent = Math.round((this.levels[this.index] / this.monthWidthValue) * 100)
      this.setLabel(`${percent}%`)
    }
    this.outTarget.disabled = this.index === 0
    this.inTarget.disabled = this.index === this.levels.length - 1
    this.fitTarget.classList.toggle("app-button--primary", this.fitted)
    this.fitTarget.classList.toggle("app-button--secondary", !this.fitted)
  }

  setLabel(text) {
    this.labelTarget.textContent = text
  }
}

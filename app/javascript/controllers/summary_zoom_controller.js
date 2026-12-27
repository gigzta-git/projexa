import { Controller } from "@hotwired/stimulus"

// Zooms the Summary trade x month grid: each step scales the table so more or fewer
// months fit in view, and Fit squeezes the whole project into the grid card.
export default class extends Controller {
  static targets = ["scroll", "table", "label", "out", "in", "fit"]

  connect() {
    this.levels = [0.55, 0.7, 0.85, 1, 1.15, 1.3]
    this.index = this.levels.indexOf(1)
    this.fitted = false
    this.boundResize = () => { if (this.fitted) this.apply() }
    window.addEventListener("resize", this.boundResize)
    this.apply()
  }

  disconnect() {
    window.removeEventListener("resize", this.boundResize)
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
      const scale = this.fitScale()
      this.applyScale(scale)
      this.setLabel("Fit")
    } else {
      const scale = this.levels[this.index]
      this.applyScale(scale)
      this.setLabel(`${Math.round(scale * 100)}%`)
    }
    this.outTarget.disabled = this.index === 0
    this.inTarget.disabled = this.index === this.levels.length - 1
    this.fitTarget.classList.toggle("app-button--primary", this.fitted)
    this.fitTarget.classList.toggle("app-button--secondary", !this.fitted)
  }

  fitScale() {
    this.tableTarget.style.zoom = "1"
    this.tableTarget.style.minWidth = "0px"
    const naturalWidth = this.tableTarget.scrollWidth
    const availableWidth = this.scrollTarget.clientWidth
    if (!naturalWidth || !availableWidth) return 1
    return Math.min(1, availableWidth / naturalWidth)
  }

  applyScale(scale) {
    this.tableTarget.style.zoom = scale
    this.tableTarget.style.minWidth = scale < 0.999 ? "0px" : "100%"
  }

  setLabel(text) {
    this.labelTarget.textContent = text
  }
}

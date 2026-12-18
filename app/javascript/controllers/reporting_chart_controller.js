import { Controller } from "@hotwired/stimulus"

// Draws one Reporting graph with Chartkick (Chart.js) from the data and options in
// the DOM, and downloads the rendered chart as a PNG. Rendering happens here rather
// than in an inline Chartkick script so it survives Turbo Frame updates (the
// timeframe controls swap the graphs frame) and respects the app's CSP.
export default class extends Controller {
  static targets = ["chart"]
  static values = {
    chartId: String,
    type: { type: String, default: "LineChart" },
    data: Array,
    options: Object,
    filename: String
  }

  connect() {
    this.boundRender = this.render.bind(this)
    if (window.Chartkick) {
      this.render()
    } else {
      window.addEventListener("chartkick:load", this.boundRender, { once: true })
    }
  }

  disconnect() {
    window.removeEventListener("chartkick:load", this.boundRender)
    const chart = this.chartInstance
    if (!chart) return
    if (window.Chartkick?.charts?.[this.chartIdValue] === chart) {
      delete window.Chartkick.charts[this.chartIdValue]
    }
    chart.destroy()
  }

  render() {
    if (!window.Chartkick || !this.hasChartTarget) return
    const chartClass = window.Chartkick[this.typeValue]
    if (!chartClass) return
    this.chartInstance = new chartClass(this.chartTarget, this.dataValue, this.optionsValue)
  }

  download() {
    const chart = this.chartInstance || window.Chartkick?.charts?.[this.chartIdValue]
    if (!chart) return

    const image = chart.toImage({ background: "#ffffff" })
    const link = document.createElement("a")
    link.href = image
    link.download = this.filenameValue || "chart.png"
    document.body.appendChild(link)
    link.click()
    link.remove()
  }
}

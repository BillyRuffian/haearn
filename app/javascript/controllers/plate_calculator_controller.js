import { Controller } from "@hotwired/stimulus"
import { planPlateLoad } from "plate_loading"

export default class extends Controller {
  static values = { weight: Number, unit: String, standard: Object }
  static targets = ["display"]

  weightValueChanged() {
    if (!this.hasDisplayTarget || !this.hasStandardValue) return

    const standard = this.standardValue
    const result = planPlateLoad(this.weightValue, standard)
    this.displayTarget.replaceChildren()
    if (!result) return

    const barWeight = this.formatWeight(standard.barWeight)
    if (result.status === "belowBar") {
      this.displayTarget.append(this.textLine("Target is below the assumed " + barWeight + " bar.", "text-warning small"))
      return
    }
    if (result.status === "oversized") {
      this.displayTarget.append(this.textLine("Target is beyond the guide’s loading range.", "text-warning small"))
      return
    }

    const actualWeight = this.formatWeight(result.loadedWeight)
    const description = result.count
      ? result.stacks.map(plate => plate.count + " × " + this.formatWeight(plate.weight)).join(" + ")
      : "Bar only"
    if (result.count) this.displayTarget.append(this.plateGraphic(result, standard.practicalCount))
    this.displayTarget.append(this.textLine(description, "plate-breakdown small mt-1"))
    const total = result.exact ? "Total load: " : "Closest load without going over: "
    this.displayTarget.append(this.textLine(total + actualWeight + " · " + barWeight + " assumed bar", "small text-muted"))
    if (!result.exact) {
      this.displayTarget.append(this.textLine("Exact load unavailable with these plates.", "text-warning small"))
    }
    if (result.count > standard.practicalCount) {
      this.displayTarget.append(this.textLine("More than " + standard.practicalCount + " plates per side may be impractical.", "text-warning small"))
    }
  }

  updateWeight(event) {
    this.weightValue = Number(event.target.value)
  }

  plateGraphic(result, limit) {
    const graphic = document.createElement("div")
    graphic.className = "plate-visualization"
    graphic.setAttribute("aria-hidden", "true")
    graphic.append(this.textLine("", "bar-end"))
    let shown = 0
    for (const plate of result.stacks) {
      for (let copy = 0; copy < plate.count && shown < limit; copy++, shown++) {
        const tile = this.textLine("", "plate")
        tile.style.backgroundColor = plate.color
        tile.style.height = plate.height + "px"
        tile.style.width = plate.width + "px"
        graphic.append(tile)
      }
    }
    graphic.append(this.textLine("", "bar-sleeve"))
    if (result.count > shown) graphic.append(this.textLine("+" + (result.count - shown), "text-muted small ms-2"))
    return graphic
  }

  formatWeight(value) {
    return new Intl.NumberFormat(document.documentElement.lang || undefined).format(value) + " " + this.unitValue
  }

  textLine(text, className) {
    const element = document.createElement("div")
    element.className = className
    element.textContent = text
    return element
  }
}

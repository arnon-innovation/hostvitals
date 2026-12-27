// Shows the values under the pointer, or at the place the arrow keys choose.
// The values come from the table below each chart, so both always agree.
class TimeChart extends HTMLElement {
  connectedCallback() {
    this.addEventListener("pointerdown", this)
    this.addEventListener("pointermove", this)
    this.addEventListener("pointerout", this)
    this.addEventListener("focusin", this)
    this.addEventListener("focusout", this)
    this.addEventListener("keydown", this)
  }

  handleEvent(event) {
    const plot = this.querySelector(".plot")
    if (!plot.contains(event.target)) return

    const last = this.rows.length - 1
    if (event.type === "pointerout" || event.type === "focusout") {
      if (!plot.contains(event.relatedTarget)) this.hide()
    } else if (event.type === "focusin") {
      if (plot.matches(":focus-visible")) this.show(last)
    } else if (event.type === "keydown") {
      const index = this.index ?? last
      const next = { ArrowLeft: index - 1, ArrowRight: index + 1, Home: 0, End: last }[event.key]
      if (event.key === "Escape") this.hide()
      if (next === undefined) return
      event.preventDefault()
      this.show(Math.min(Math.max(next, 0), last))
    } else {
      const box = plot.getBoundingClientRect()
      const place = (event.clientX - box.left) / box.width
      this.show(Math.round(Math.min(Math.max(place, 0), 1) * last))
    }
  }

  get rows() { return this.querySelectorAll("tbody tr") }

  show(index) {
    this.index = index
    const cells = [...this.rows[index].cells].map((cell) => cell.textContent)
    const names = [...this.querySelectorAll("thead th")].map((cell) => cell.textContent)
    const place = index / (this.rows.length - 1)

    const cursor = this.querySelector(".cursor")
    cursor.style.left = `${place * 100}%`
    cursor.hidden = false

    const readout = this.querySelector(".readout")
    readout.replaceChildren(...cells.map((text, column) => {
      const line = document.createElement("div")
      if (column === 0) {
        line.textContent = text
        return line
      }
      const value = document.createElement("strong")
      value.textContent = text
      const key = document.createElement("i")
      key.className = `s${column}`
      line.append(key, value, ` ${names[column]}`)
      return line
    }))
    readout.hidden = false
    // Stays inside the chart on both sides.
    readout.style.left = `${place * (this.querySelector(".plot").clientWidth - readout.offsetWidth)}px`
  }

  hide() {
    this.index = undefined
    this.querySelector(".cursor").hidden = this.querySelector(".readout").hidden = true
  }
}

customElements.define("time-chart", TimeChart)

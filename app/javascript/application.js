import { Turbo } from "@hotwired/turbo-rails"
import "charts"

// The server writes times in the time zone of the browser. See ApplicationController.
const zone = Intl.DateTimeFormat().resolvedOptions().timeZone
document.cookie = `time_zone=${encodeURIComponent(zone)}; path=/; max-age=31536000; samesite=lax`

// Pages with current values load again every minute, as often as the agents are read.
// When the web app does not answer, the page stays and says that its values may be old.
setInterval(async () => {
  if (document.hidden || !document.querySelector("[data-refresh]")) return

  const answers = await fetch("/up", { cache: "no-store" }).then((response) => response.ok, () => false)
  document.querySelector("[data-offline]").hidden = answers
  if (answers) Turbo.visit(location.href, { action: "replace" })
}, 60_000)

// A table the reader opened stays open then.
addEventListener("turbo:before-morph-attribute", (event) => {
  if (event.target.matches("details") && event.detail.attributeName === "open") event.preventDefault()
})

addEventListener("change", (event) => {
  if (event.target.matches("form.filters select")) event.target.form.requestSubmit()
})

addEventListener("click", (event) => {
  if (event.target.matches("[data-print]")) window.print()
})

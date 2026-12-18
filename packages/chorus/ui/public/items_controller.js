import { Controller } from "/vendor/stimulus.js"

// The selection on an Items page (the ui's keys controller moves it, J/K; a click picks a row): the
// menus' forms write to it (S, P, ⌘K: each form a PATCH of its row's data-write, /items/<id>, which
// Turbo sends with the page's CSRF token; their buttons enabled once there is one), ⌘. copies its id, ⌘⇧. its branch name (<id>-<slug>: a branch chorus derives progress from).
// The selection bar shows once a row is selected (Linear's; never on a touch screen: CSS). On an item's
// page the item is the selection (data-item-page), without being drawn as a selected row.
export default class extends Controller {
  static targets = ["form", "write", "label", "bar"]
  static values = { repo: String }

  connect() {
    this.onSelect = (event) => this.adopt(event.detail.row)
    this.element.addEventListener("keys:select", this.onSelect)
    this.onSubmitEnd = () => document.querySelectorAll(".items-menu:popover-open, .items-palette:popover-open")
      .forEach((pop) => pop.hidePopover())
    document.addEventListener("turbo:submit-end", this.onSubmitEnd)
    const selected = this.element.querySelector('[data-keys-row][aria-selected="true"], [data-item-page]')
    if (selected) this.adopt(selected)
  }

  disconnect() {
    this.element.removeEventListener("keys:select", this.onSelect)
    document.removeEventListener("turbo:submit-end", this.onSubmitEnd)
  }

  // A click on a row (not on its link) selects it, as J/K would
  pick(event) {
    if (event.target.closest("a, button, input, select")) return
    const row = event.currentTarget
    for (const other of this.element.querySelectorAll('[data-keys-row][aria-selected="true"]')) {
      other.removeAttribute("aria-selected")
    }
    row.setAttribute("aria-selected", "true")
    this.adopt(row)
  }

  adopt(row) {
    this.row = row
    // A row that is no item (a document's) has nothing to write to: the menus stay off
    const write = row.dataset.write
    if (write) for (const form of this.formTargets) form.action = write
    for (const button of this.writeTargets) button.disabled = !write
    if (this.hasLabelTarget) this.labelTarget.textContent = row.dataset.id
    if (this.hasBarTarget && !("itemPage" in row.dataset)) this.barTarget.classList.remove("hidden")
  }

  open() {
    if (!this.row?.dataset.href) return
    window.Turbo ? window.Turbo.visit(this.row.dataset.href) : (location.href = this.row.dataset.href)
  }

  copyId() { this.copy(this.row?.dataset.id) }

  copyBranch() { this.copy(this.row?.dataset.branch) }

  // The project setting: a GET that keeps it (a cookie) and comes back here
  project(event) {
    const url = `/items/project?repo=${encodeURIComponent(event.target.value)}&back=${encodeURIComponent(location.pathname)}`
    window.Turbo ? window.Turbo.visit(url) : (location.href = url)
  }

  async copy(text) {
    if (!text) return this.say("Select an item first (J/K)")
    try {
      await navigator.clipboard.writeText(text)
    } catch {
      // Not a secure context (another machine over http): the old way
      const area = Object.assign(document.createElement("textarea"), { value: text })
      document.body.append(area)
      area.select()
      document.execCommand("copy")
      area.remove()
    }
    this.say(`Copied ${text}`)
  }

  say(text) {
    const flash = document.getElementById("plugin-flash")
    if (flash) flash.textContent = text
  }
}

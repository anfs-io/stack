import { Controller } from "/vendor/stimulus.js"
import { blankNames, focusSelector } from "./filters.js"

// The filter bar (Views::Items::FilterBar): a GET form whose submission reloads the page's Turbo
// frame and advances the address bar. Without JS its Apply button sends it; here a ticked choice in
// the Add filter menu (ruby_ui's combobox) sends it at once and the search after a pause, Apply
// goes, blank fields are left out of the URL, and the control that changed has the focus again
// once the frame is replaced (the menu opened again when the change was in it), from `pending`: the
// form is a new element by then.
const PAUSE = 300
let pending = null

export default class extends Controller {
  static targets = ["apply", "menu", "add", "find"]

  connect() {
    if (this.hasApplyTarget) this.applyTarget.remove() // a change sends the form; [hidden] would lose to its utilities
    const restore = pending
    pending = null
    if (restore) requestAnimationFrame(() => this.restore(restore))
  }

  disconnect() {
    clearTimeout(this.timer)
  }

  // formdata: drop what is blank, so ?q= never reaches the address bar
  prune(event) {
    for (const name of blankNames(event.formData.entries())) event.formData.delete(name)
  }

  changed(event) {
    const control = event.target
    if (control.type !== "checkbox") return
    this.send(control)
  }

  typed(event) {
    const control = event.target
    if (control.type !== "search" || control.name !== "q") return
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.send(control), PAUSE)
  }

  send(control) {
    pending = {
      selector: focusSelector(control),
      menu: this.hasMenuTarget && this.menuTarget.matches(":popover-open"),
      find: this.hasFindTarget ? this.findTarget.value : "",
      caret: control.name === "q" ? control.selectionStart : null,
    }
    this.element.requestSubmit()
  }

  restore({ selector, menu, find, caret }) {
    if (menu && this.hasAddTarget) {
      this.restoring = true // the menu's toggle event comes later: opened() leaves the focus to this
      this.findTarget.value = find
      this.findTarget.dispatchEvent(new Event("search"))
      this.addTarget.click()
    }
    const control = selector && this.element.querySelector(selector)
    if (!control) return
    control.focus()
    if (caret !== null && caret !== undefined) control.setSelectionRange?.(caret, caret)
  }

  // A chip's values: the menu, searched for that filter ("State: ")
  reveal(event) {
    if (!this.hasAddTarget) return
    this.findTarget.value = `${event.currentTarget.dataset.filter}: `
    this.findTarget.dispatchEvent(new Event("search"))
    if (!this.menuTarget.matches(":popover-open")) this.addTarget.click()
  }

  // The menu opened: the focus in its search, unless a change is being given back its focus
  opened(event) {
    if (event.newState !== "open") return
    if (this.restoring) {
      this.restoring = false
      return
    }
    this.findTarget.focus()
  }
}

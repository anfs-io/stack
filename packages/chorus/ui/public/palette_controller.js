import { Controller } from "/vendor/stimulus.js"

// ⌘K: the verbs for the selection (state, priority, copy, open, go to), as typed; Enter runs the
// first one shown. Each command is a button or link of the page (a state's button submits the
// S menu's form, by its form attribute).
export default class extends Controller {
  static targets = ["input", "command"]

  open() {
    requestAnimationFrame(() => {
      this.inputTarget.value = ""
      this.filter()
      this.inputTarget.focus()
    })
  }

  filter() {
    const words = this.inputTarget.value.toLowerCase().split(/\s+/).filter(Boolean)
    for (const command of this.commandTargets) {
      const text = command.textContent.toLowerCase()
      command.closest("li").hidden = !words.every((word) => text.includes(word)) || command.disabled
    }
  }

  run(event) {
    event.preventDefault()
    const first = this.commandTargets.find((command) => !command.closest("li").hidden && !command.disabled)
    if (!first) return
    this.element.hidePopover()
    first.click()
  }
}

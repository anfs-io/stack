// The filter bar's arithmetic (filters_controller.js), what spec/js/filters_test.mjs tests under node.

// The names a GET form should not send: those whose every value is blank (an empty search), so the
// address bar keeps only what filters. entries: [[name, value]] (a FormData's).
export function blankNames(entries) {
  const blank = new Map()
  for (const [name, value] of entries) {
    const empty = typeof value === "string" && value.trim() === ""
    blank.set(name, (blank.get(name) ?? true) && empty)
  }
  return [...blank].filter(([, empty]) => empty).map(([name]) => name)
}

// The control to give the focus back to after the frame is replaced: a CSS selector for the
// control that changed (a choice by name and value, the search by name).
export function focusSelector(control) {
  if (!control?.name) return null
  const name = `[name="${cssString(control.name)}"]`
  return control.type === "checkbox" ? `input${name}[value="${cssString(control.value)}"]` : `input${name}`
}

function cssString(text) {
  return String(text).replace(/["\\]/g, "\\$&")
}

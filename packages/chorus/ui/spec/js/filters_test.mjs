// The filter bar's arithmetic (public/filters.js), under node: node --test spec/js
import { test } from "node:test"
import assert from "node:assert/strict"
import { blankNames, focusSelector } from "../../public/filters.js"

test("blank fields are left out of the URL, filled ones kept", () => {
  assert.deepEqual(blankNames([["q", ""], ["state", "ready"], ["group", " "]]), ["q", "group"])
  assert.deepEqual(blankNames([["q", "rpc"], ["state", "ready"], ["state", "draft"]]), [])
})

test("a name with any value is kept", () => {
  assert.deepEqual(blankNames([["tags", ""], ["tags", "toolkit"]]), [])
})

test("the focus goes back to the choice that changed, or the search", () => {
  assert.equal(focusSelector({ type: "checkbox", name: "state", value: "ready" }), 'input[name="state"][value="ready"]')
  assert.equal(focusSelector({ type: "search", name: "q", value: "x" }), 'input[name="q"]')
  assert.equal(focusSelector({ type: "checkbox", name: "tags", value: 'a"b' }), 'input[name="tags"][value="a\\"b"]')
  assert.equal(focusSelector(null), null)
})

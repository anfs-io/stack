# Stimulus and Turbo patterns

## The order of tools

Reach for each only when the one before it cannot do the job (Rails Designer,
[turbo-drive-frame-stream-morph](https://railsdesigner.com/turbo-drive-frame-stream-morph/)):

1. **A link or a form** (Turbo Drive): a full page, the URL is the state.
2. **A Turbo Frame**: replace one region (a table body after a filter, a modal's content).
3. **A Turbo Stream**: change several places, or push from the server (a new row, a counter).
4. **Morph** (`turbo_refreshes_with method: :morph, scroll: :preserve`): re-render the page and
   keep scroll and focus; the simplest live update when the page is cheap to render.
5. **Stimulus**: only what the browser must do (keys, drag, copy, open/close, optimistic insert).
6. **Native HTML first**: `<dialog closedby="any">`, `popover`, `<details>`, `datalist`,
   `input type=date`: no JS, accessible by default.

## Rules that save bugs

- A controller cleans up in `disconnect()` what it set up in `connect()` (listeners on
  `window`, timers, chart instances): Turbo connects and disconnects them on every visit.
- React to inserted rows with `*TargetConnected()` callbacks, not a MutationObserver
  ([lesser-known-stimulus-features](https://railsdesigner.com/lesser-known-stimulus-features/)).
- State lives in Stimulus values (`*ValueChanged()` re-renders) or in data attributes styled by
  Tailwind (`group-data-open/x:`), not in ad-hoc classes toggled from several places.
- Fetch with `@rails/request.js` (CSRF and Turbo Stream responses handled), not bare `fetch`.
- Submit locking is symmetric: disable on `turbo:submit-start`, re-enable on
  `turbo:submit-end`; reset a form only when `event.detail.success`.
- No fixed timeouts standing in for "the request finished" (Hotwire Club's guardrail).
- Every action has a pending state: Turbo sets `aria-busy` on a frame and on a submitting form;
  style it (`aria-busy:opacity-50`) before adding JS.
- Keys: `keydown.meta+enter->form#submit`, `keydown./@window->search#focus`; never fire a
  shortcut while the target is an input or textarea.

## Which Rails Designer article to read

Read the article before building the piece; write it in the app's style. The articles state no
licence: take the idea, write your own code, link the article in a comment if it helps the next
reader. All at `https://railsdesigner.com/<slug>/`.

| Building | Read | The idea |
| --- | --- | --- |
| A modal or slide-over from a link | `dialog-turboframe` | One `<dialog>` in the layout holding a `turbo-frame id="modal"`; links target the frame and open it; a `type` attribute switches centred modal vs slide-over; `starting:` for the entrance; a bottom sheet on phones |
| Validation errors inside a modal | `turbo-frame-form-validations` | Re-render the form into the frame with 422 |
| Opening a modal from the URL | `rails-turbo-frame-on-load` | Deep links to a modal |
| A confirm with real content | `turboless-confirm`, `custom-confirm-dialog` | A per-record `<dialog>` holding the real `button_to`, naming the record; or replace Turbo's confirm globally |
| A dropdown or context menu | `a-reusable-dropdown-with-custom-elements-and-popover-api` | A custom element; `popover="auto"` for light-dismiss and one-open-at-a-time; `role=menu`, arrow keys wrap, Escape returns focus |
| A tooltip | `a-reusable-tooltip-built-with-a-custom-element` | `display: contents` wrapper, `popover="hint"`, `title` fallback |
| Inline editing | `custom-element-inline-edit` | Click a field to swap in an input with its classes; PATCH on blur |
| Optimistic insert | `turbo-powered-optimistic-ui`, `custom-elements` | On `turbo:submit-start`, clone a `<template>` filled from FormData; the server's stream replaces it |
| Loading state of a frame | `visual-loading-turbo-frames` | CSS on `[aria-busy="true"]`, keep the stale content visible |
| Submit button busy state | `disable-submit-turbo-tailwind` | Tailwind variants on the submitting form |
| Undo after delete | `undo-actions` | A toast with Undo instead of a confirm |
| Flash and toasts | `flash-in-rails` | Flash as toasts, from redirects and streams |
| Skeletons | `rails-skeleton-ui` | Placeholder shapes while a frame loads |
| Bulk selection | `shift-selection` | Shift+click ranges; a count value shows the bulk-actions bar |
| Drag to reorder, kanban | `kanban-rails-hotwire`, `extending-kanban-rails-hotwire` | SortableJS, PATCH the position with request.js, `positioning` gem |
| Keyboard shortcuts | `keyboard-events-with-stimulus`, `rails-hotkeys` | Stimulus key filters and a custom key schema; `@github/hotkey` for GitHub-style sequences (`g c`) |
| Click outside, throttling | `stimulus-custom-action-options` | `registerActionOption("whenOutside", ...)` gives `click@window->x#hide:whenOutside` |
| Controllers talking | `communication-between-stimulus-controllers` | Outlets |
| Live counters, title and favicon | `update-page-title-turbo`, `update-favicon-badge-turbo-stream`, `progress-bar-turbo` | Custom stream actions: a Ruby tag-builder helper plus `Turbo.StreamActions.<name>` |
| Animated stream insert/remove | `turbo-stream-transitions` | Enter and leave transitions on stream actions |
| Nested forms (line items) | `rails-nested-forms-with-turbo`, `rails-nested-form-with-stimulus` | Add and remove rows with Turbo or a `<template>` |
| Multi-step form | `multistep-forms` | Wizard steps |
| "Save and add another" | `save-and-another` | A second submit button |
| Styling every Rails form | `a-form-builder-to-style-every-rails-form`, `disable-field-with-errors` | A FormBuilder with Tailwind classes; drop `field_with_errors` |
| Component variants | `multiple-component-variants` | `variant.inquiry` plus `class_names`: maps onto Phlex variant hashes |
| Theme from one hue | `building-customizable-tailwind-themes` | OKLCH scale in `@theme` from one hue variable |
| State-driven styling | `data-attributes-magic` | Data attributes plus named groups instead of class toggling |
| Resizable sidebar | `resize-with-stimulus` | |
| Product tour | `onboarding-with-js-and-css` | Anchored tour steps |
| Uploads with preview | `drag-drop-image-preview-stimulus`, `direct-upload-stimulus` | |
| Remembering UI state | `localstorage-stimulus` | Collapsed panels, chosen tabs |
| Design basics for developers | `design-tips-for-developers`, `color-for-rails-developers`, `typography-for-rails` | |
| CSS that replaces JS | `modern-css-overview`, `css-isolation`, `accordion-without-javascript` | `@starting-style`, `isolation` for z-index, `<details>` |

The full index, about 200 articles, is <https://railsdesigner.com/articles/>: search it for the
component at hand before writing one.

## Other references

- Hotwire Club's agent skills (MIT; `thehotwireclub/hotwire_club-skills`): `hwc-ux-feedback`
  (busy states, progress, frame error boundaries, optimistic UI with morph) and
  `hwc-forms-validation`. Install them where the app is a Hotwire app
  (`{repo: thehotwireclub/hotwire_club-skills, skills: [hwc-ux-feedback, hwc-forms-validation]}`).
- Turbo handbook: <https://turbo.hotwired.dev/handbook/introduction>; Stimulus reference:
  <https://stimulus.hotwired.dev/reference/controllers>.

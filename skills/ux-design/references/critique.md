# Critique from screenshots

Look at what you built before you report it, and when the person sends a screenshot ("this looks
off", "make it better"). A picture shows what the code does not: alignment, weight, crowding.

## Taking screenshots

Use whatever browser tooling the session has (a browser MCP, Playwright); else headless Chrome
or Chromium, which needs nothing installed beyond the browser:

```bash
# macOS (Linux: chromium or google-chrome on PATH)
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
out=${TMPDIR:-/tmp}/shots; mkdir -p "$out"
url=http://127.0.0.1:3000/contacts
for w in 1280x800 375x812; do
  "$chrome" --headless=new --disable-gpu --hide-scrollbars --window-size=${w/x/,} \
    --screenshot="$out/contacts-$w.png" "$url" 2>/dev/null
done
```

- **Widths**: 1280 (laptop) and 375 (phone); 768 when the layout has a tablet breakpoint.
- **Full page**: headless Chrome captures the window only; raise the height
  (`--window-size=1280,2400`) or use Playwright (`npx playwright screenshot --full-page
  --viewport-size=1280,800 <url> out.png`).
- **Dark mode**: `--force-dark-mode` makes `prefers-color-scheme: dark` match; an app whose
  theme is a class it stores (ruby_ui's ThemeToggle: `.dark` on `<html>` from `localStorage`)
  follows the system only when nothing is stored, which is the case in a fresh headless
  profile. To force the class, use Playwright (`page.emulateMedia({colorScheme: "dark"})`, or
  set `localStorage.theme` in an init script).
- **Signed-in pages**: a dev-only login route, a session cookie (`--cookie` is not a Chrome
  flag: use Playwright's `context.addCookies`), or a seeded demo user.
- **States**: render each state on purpose (empty data, a forced error, a slow response) and
  shoot it; a seed or a query param per state is worth it for screens you will iterate on.
- Save to the session's scratch directory, and give the person the paths. Read each image back
  (the Read tool shows images) before you judge it.

## Writing the critique

Look in this order, and write what you see, not what the code intended:

1. **First impression** (two seconds): what is this, what do I do here, what stands out. Is
   that the right thing?
2. **Hierarchy and grouping**: squint. Do the weights match the importance? Is anything
   competing with the primary action? Are groups clear without borders?
3. **Alignment and spacing**: shared edges, consistent gaps, nothing cramped, nothing floating.
4. **Consistency**: with the app's other screens and its components.
5. **States and edge content**: long names, empty values, 0 and 10,000 rows, errors.
6. **Accessibility**: contrast of muted text and badges, focus, target sizes on the phone shot.

Report as a table, most severe first (severity from references/checklist.md), then the three
fixes that matter most:

```markdown
| Sev | Where | Now | Change to | Why |
| --- | --- | --- | --- | --- |
| P1 | Contacts header | Three solid buttons (New, Import, Export) | "New contact" solid; Import/Export in a ⋯ menu | One primary action; import is weekly |
| P1 | Table, empty filter | Blank table body | "No contacts match" + Clear filters | Empty state hides the cause |
| P2 | Row status | Raw `text-green-600` text | Status Badge (success) | One status language |

Top 3: 1) one primary action, 2) filtered-empty state, 3) status badges.
```

When the fix is a design choice rather than a defect, turn it into options (SKILL.md, "Options,
not open questions"), with before/after screenshots when you can build both cheaply.

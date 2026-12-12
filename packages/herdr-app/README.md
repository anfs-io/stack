# herdr-app

The Herdr desktop app: spaces, tabs and panes, with every agent's state (working, blocked, done,
idle) in the sidebar. It runs on herdr-core, from stack/herdr. It draws; the core runs the
terminals, so closing the window leaves them running.

**ppm installs the app with its vendor installer** (`https://releases.herdr.dev/app/install.sh`;
there is no cask) when `~/Applications/Herdr.app` is missing: no sudo. An installed app is left
alone, since it updates itself. If the download fails, get it from https://herdr.dev/download/.

| What | Where |
|---|---|
| the app | `~/Applications/Herdr.app` (your Applications folder, not `/Applications`); `~/.local/bin/herdr-app` |
| its settings | `~/.config/herdr-app/settings.json` (`$HERDR_APP_HOME` moves it) |
| the core it uses | stack/herdr's `~/.local/bin/herdr-core`: the app's installer installs a core only when there's none, and the app finds this one |

macOS on Apple silicon only: the app has no Intel build. It has Linux builds too; this package is
macOS-only for now.

## What this package does

- **Depends on stack/herdr**, so the core is there before the app looks for one.
- **Sets one key in the app's settings, `"updates": "notify"`.** By default (`auto`) the app updates
  itself and the core every hour. With `notify` it offers the update and you choose.
  - The file stays the app's: only that key is touched, and every other key is kept.
  - If the file is missing, it is created with only that key; the app fills in the rest.
  - `"off"` or `"notify"`, if you chose one, is kept.
  - The app writes `auto` as no key at all, so choosing Auto in its Settings lasts only until the
    next `ppm install herdr-app`.
- **Removing it** deletes `~/Applications/Herdr.app` and its `~/.local/bin/herdr-app` link, and takes
  the key out again if it still says `notify`. It refuses while the app is running (quit it first;
  its terminals keep running in herdr-core). herdr-core stays: it's stack/herdr's.

## Starting agents

From the app's agent menu, or by typing in a pane's shell, agents start through your interactive
login shell (`$SHELL -lic`), so fnox's wrappers give pi and opencode their keys. From the command
line, use `hca` (stack/herdr's README, "the launch rule").

## Tests

`timeout 300 bats packages/herdr-app/tests </dev/null`, run in a temp HOME. They check the install
(a curl stub), the settings merge (other keys kept, a missing file, a file that isn't JSON) and the
removal.

#!/usr/bin/env bats
# -n (--dry-run) on what changes the machine: sync, update, space link, space unlink, space apply.
# Each prints the plan and changes nothing: no file under HOME is made, changed or removed (the
# vaults, links.yml, the record of links, the plugin cache), and curl downloads nothing.
# Run: bats packages/obsidian/tests/dry-run.bats

load helper
setup() {
  ovm_setup
  VAULTS="$XDG_DATA_HOME/ovm/vaults"
}

# Every path under HOME, with each file's checksum and each link's target
snapshot() {
  (cd "$HOME" && find . -path ./.local/lib -prune -o -print | LC_ALL=C sort | while IFS= read -r f; do
    if [[ -L "$f" ]]; then printf '%s -> %s\n' "$f" "$(readlink "$f")"
    elif [[ -f "$f" ]]; then printf '%s %s\n' "$f" "$(cksum < "$f")"
    else printf '%s\n' "$f"; fi
  done)
}

@test "sync -n and update -n: the plan per vault (placed, enabled, kept, updated), nothing changed, nothing downloaded" {
  ovm new a --no-plugins >/dev/null
  plugin_at a templater-obsidian 0.9.0
  : > "$CURL_LOG"
  local before
  before=$(snapshot)
  run ovm sync -n a
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "${lines[0]}" = "Plan for ovm sync a; nothing is changed (-n):" ]
  [[ "$output" == *"a (~/.local/share/ovm/vaults/a):"* ]]
  [[ "$output" == *"keep     templater-obsidian 0.9.0: it is there (the pin is 1.0.0)"* ]]
  [[ "$output" == *"place    obsidian-shellcommands 1.0.0 in ~/.local/share/ovm/vaults/a/.obsidian/plugins/obsidian-shellcommands (from github.com/"* ]]
  [[ "$output" == *"enable   obsidian-shellcommands obsidian-meta-bind-plugin in ~/.local/share/ovm/vaults/a/.obsidian/community-plugins.json (made)"* ]]
  [ "${lines[-1]}" = "Nothing is changed (-n)" ]
  # not the run's own words
  not grep -q "placed\|If you have not yet" <<< "$output"
  [ "$(snapshot)" = "$before" ]
  [ ! -s "$CURL_LOG" ]

  run ovm update --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"update   templater-obsidian 0.9.0 -> 1.0.0 in ~/.local/share/ovm/vaults/a/.obsidian/plugins/templater-obsidian"* ]]
  [[ "$output" == *"nothing  obsidian-shellcommands: not in this vault (ovm sync places it)"* ]]
  not grep -q "Reload app" <<< "$output"
  [ "$(snapshot)" = "$before" ]
  [ ! -s "$CURL_LOG" ]

  # --json: JSON lines only
  run ovm sync -n --json a
  [ "$status" -eq 0 ]
  yq -p json -o yaml '.' <<< "$output" >/dev/null
  [ "$(snapshot)" = "$before" ]
}

@test "space link -n, unlink -n, apply -n: the plan (links.yml's entry, the link), nothing changed" {
  ovm new notes --no-plugins >/dev/null
  mkdir -p "$VAULTS/notes/spaces/product"
  level acme
  level acme/main
  level acme/main/later -
  local link="$HOME/spaces/acme/main/product" before
  before=$(snapshot)
  run ovm space link -n notes/product acme/main
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$output" = "Plan for ovm space link notes/product acme/main; nothing is changed (-n):
  make     ~/.config/ovm/links.yml (no links are declared yet)
  declare  notes/product -> acme/main in ~/.config/ovm/links.yml
  link     ~/spaces/acme/main/product -> ~/.local/share/ovm/vaults/notes/spaces/product (nothing is there)
Nothing is changed (-n)" ]
  [ "$(snapshot)" = "$before" ]
  run ovm space link -n notes/product acme/main/later
  [[ "$output" == *"pending  notes/product -> acme/main/later: the wsm space is not installed"* ]]
  [ "$(snapshot)" = "$before" ]

  # linked for real; then unlink -n and apply -n change nothing
  ovm space link notes/product acme/main >/dev/null
  [ -L "$link" ]
  before=$(snapshot)
  run ovm space link -n notes/product acme/main
  [[ "$output" == *"nothing  notes/product -> acme/main is declared already"*"nothing  ~/spaces/acme/main/product: linked already"* ]]
  run ovm space unlink -n notes/product
  [ "$status" -eq 0 ]
  [ "$output" = "Plan for ovm space unlink notes/product; nothing is changed (-n):
  unlink   ~/spaces/acme/main/product (ovm's link to ~/.local/share/ovm/vaults/notes/spaces/product)
  undeclare notes/product -> acme/main in ~/.config/ovm/links.yml
Nothing is changed (-n)" ]
  [ "$(snapshot)" = "$before" ]
  rm "$link"
  before=$(snapshot)
  run ovm space apply -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"link     ~/spaces/acme/main/product -> ~/.local/share/ovm/vaults/notes/spaces/product (nothing is there)"* ]]
  [ "$(snapshot)" = "$before" ]
  [ ! -e "$link" ]
}

@test "space remove -n: the plan (every link, every entry, the folder kept), nothing changed; without -y the plan before the question" {
  ovm new notes --no-plugins >/dev/null
  mkdir -p "$VAULTS/notes/spaces/product"
  level acme
  level acme/main
  ovm space link notes/product acme/main >/dev/null
  ovm space link notes/product acme >/dev/null
  local before
  before=$(snapshot)
  run ovm space remove -n notes/product
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$output" = "Plan for ovm space remove notes/product; nothing is changed (-n):
  unlink   ~/spaces/acme/main/product (ovm's link to ~/.local/share/ovm/vaults/notes/spaces/product)
  undeclare notes/product -> acme/main in ~/.config/ovm/links.yml
  unlink   ~/spaces/acme/product (ovm's link to ~/.local/share/ovm/vaults/notes/spaces/product)
  undeclare notes/product -> acme in ~/.config/ovm/links.yml
  keep     ~/.local/share/ovm/vaults/notes/spaces/product and its notes
Nothing is changed (-n)" ]
  [ "$(snapshot)" = "$before" ]
  run ovm space rm notes/product </dev/null
  [ "$status" -eq 77 ]
  [[ "$output" == "ovm space remove notes/product will:"*"unlink   ~/spaces/acme/main/product"* ]]
  [ "$(snapshot)" = "$before" ]
}

# An LGAT-shaped organisation (anfs-kkeka; anfs-ici0c), built in a test HOME: a tree of spaces, each
# with its own docs store or none (it reads its parent's), code repos in their spaces, the top's
# docs the register. Load it after helper (chorus_setup first: the stubs, file, repo, wsm_*):
#
#   load helper
#   load fixtures/org-tree
#   setup() { chorus_setup; org_tree; }
#
# The tree (ORG_* name its store ids and directories):
#
#   lgat            docs (prefix lgat, the register); policy grants lgat/marketing demand
#   lgat/technical  docs (prefix tech); rails and solana, code repos in its tree; guard block
#   lgat/marketing  no docs (it reads lgat's); website, a code repo
#   lgat/product    docs (prefix prod)
#
# lgat's store: an item (lgat-v1s0, the vision), a unit (brand) and the brand guideline, a doc
# (guides/brand-guideline.md). technical's: an item (tech-r41l) whose refs: name lgat-v1s0.
# org_space adds a space after the fact (one with no docs: it inherits); org_own_docs gives a space
# its own docs store (a split). Everything is under ~/spaces/<space>; nothing leaves the temp HOME.

# shellcheck disable=SC2034 # read by the tests that load it
ORG_LGAT_ID=lgat0a0a0a ORG_TECH_ID=tech1b1b1b ORG_PROD_ID=prod2c2c2c ORG_MKT_ID=mkt3d3d3d3

# <id> <title> [state] [body] [front matter lines, \n-escaped]: an item's file
org_item() {
  printf -- '---\ntype: item\nid: %s\ntitle: %s\nkind: plan\nstate: %s\n%b---\n\n# %s\n\n%b\n' \
    "$1" "$2" "${3:-ready}" "${5:-}" "$2" "${4:-}"
}

# <space> <prefix> <store id> [path content ...]: <space>'s docs store (~/spaces/<space>/docs, a
# git clone, committed), wsm's record of it (role docs) and of its space's docs role (own)
org_store() {
  local s="$1" p="$2" id="$3" d="spaces/$1/docs" parent="${1%/*}"
  [[ "$parent" != "$s" ]] || parent=""
  shift 3
  repo "$d"
  file "$d/chorus.yml" "prefix: $p\n"
  file "$d/.anfs/id" "$id\n"
  file "$d/README.md" "# $s\n\nchorus-format: 2.1\n"
  mkdir -p "$HOME/$d/items"
  while [[ $# -ge 2 ]]; do file "$d/$1" "$2"; shift 2; done
  git -C "$HOME/$d" add -A && git -C "$HOME/$d" commit -q -m docs
  wsm_repo "$s/docs" "$d" docs "$s"
  _org_role "$s" "$s/docs" own "$parent"
}

# <space> <repo name>: a code repo of <space> (~/spaces/<space>/<name>, one commit), wsm's record
org_code() {
  repo "spaces/$1/$2"
  wsm_repo "$1/$2" "spaces/$1/$2" code "$1"
}

# <space> [space.yml body, \n-escaped]: an installed space with no docs of its own: its docs role
# resolves to its nearest ancestor's (wsm role ls's from: that space)
org_space() {
  local s="$1" parent="${1%/*}" up docs
  up="$parent"
  while [[ -n "$up" ]]; do
    docs=$(jq -r --arg s "$up" 'map(select(.space == $s and .from == "own")) | .[0].repository // empty' "$STUB/roles.json")
    [[ -z "$docs" ]] || break
    [[ "$up" == */* ]] && up="${up%/*}" || up=""
  done
  _org_role "$s" "$docs" "${up:-own}" "$parent"
  wsm_space "$s" "spaces/$s"
  file "spaces/$s/space.yml" "${2:-repositories: []\n}"
}

# <space> <prefix> <store id> [path content ...]: a split: <space>, which read its parent's docs,
# gains its own store; its docs role (and its descendants' that read through it) moves to it
org_own_docs() {
  local s="$1" old
  old=$(jq -r --arg s "$s" 'map(select(.space == $s)) | .[0].repository // empty' "$STUB/roles.json")
  org_store "$@"
  jq --arg s "$s" --arg old "$old" --arg r "$s/docs" \
    'map(if (.space | startswith($s + "/")) and .repository == $old then .repository = $r | .from = $s else . end)' \
    "$STUB/roles.json" > "$STUB/roles.tmp" && mv "$STUB/roles.tmp" "$STUB/roles.json"
  # its space.yml is edited (the docs repository added): the cache, which watches it, is stale
  touch "$HOME/spaces/$s/space.yml"
  rm -f "$HOME/.cache/chorus/projects.tsv" "$HOME/.cache/chorus/stores.tsv"
}

# <space> <repository> <from> <parent>: wsm role ls's docs entry of <space>, replacing any
_org_role() {
  [[ -f "$STUB/roles.json" ]] || printf '[]\n' > "$STUB/roles.json"
  jq --arg s "$1" 'map(select(.space != $s))' "$STUB/roles.json" > "$STUB/roles.tmp" && mv "$STUB/roles.tmp" "$STUB/roles.json"
  wsm_role "$1" "$2" "$3" "$4"
}

org_tree() {
  org_store lgat lgat "$ORG_LGAT_ID" \
    items/lgat-v1s0-the-company-vision.md "$(org_item lgat-v1s0 'The company vision' ready 'What LGAT is for: the vision every department plans against.' 'unit: brand\n')" \
    units/brand.md '---\ntype: unit\nid: brand\nobjective: One brand everywhere\nstate: active\n---\n\n# brand\n' \
    guides/brand-guideline.md '---\ntype: guide\ntitle: Brand guideline\n---\n\n# Brand guideline\n\nThe logo, its colours and the typeface (Inter) every department uses.\n'
  wsm_space lgat spaces/lgat
  file spaces/lgat/space.yml 'repositories: []\npolicy: {guard: block, notices: {demand: [lgat/marketing]}}\n'

  org_store lgat/technical tech "$ORG_TECH_ID" \
    items/tech-r41l-the-rails-app.md "$(org_item tech-r41l 'The Rails app' draft 'It serves the vision.' "refs: [{store: $ORG_LGAT_ID, id: lgat-v1s0}]\n")"
  wsm_space lgat/technical spaces/lgat/technical
  file spaces/lgat/technical/space.yml 'repositories: []\npolicy: {guard: block}\n'
  org_code lgat/technical rails
  org_code lgat/technical solana

  org_space lgat/marketing
  org_code lgat/marketing website

  org_store lgat/product prod "$ORG_PROD_ID"
  wsm_space lgat/product spaces/lgat/product
  file spaces/lgat/product/space.yml 'repositories: []\n'
  rm -f "$HOME/.cache/chorus/projects.tsv" "$HOME/.cache/chorus/stores.tsv"
}

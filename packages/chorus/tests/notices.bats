#!/usr/bin/env bats
# The register (anfs-zil8n; anfs-ici0c "The register", "Where the register lives"; FORMAT.md 2.12):
# notices published to the register a space resolves to (the top's docs store by default), RACI per
# notice, each addressed space's status computed from its response (a Q&A sidecar) and its items
# (refs: to the notice, every store's index), the register in order and what is in force. A temp
# tree: org (its docs: the register; its policy grants org/marketing), org/marketing (its own
# docs, the brand guideline), org/tech (its own docs), org/product (no docs: it reads org's).
# Run: bats packages/chorus/tests/notices.bats </dev/null

load helper
bats_require_minimum_version 1.5.0
setup() {
  chorus_setup
  # 2027-01-05 12:00 UTC
  export CHORUS_NOW=1799150400
}

# <space> <prefix> <store id> <files: path content ...>: a docs store of <space>, committed
store() {
  local s="$1" p="$2" id="$3" d="spaces/$1/docs"
  shift 3
  repo "$d"
  file "$d/chorus.yml" "prefix: $p\n"
  file "$d/.anfs/id" "$id\n"
  file "$d/README.md" "# $s\n\nchorus-format: 2.1\n"
  mkdir -p "$HOME/$d/items"
  while [[ $# -ge 2 ]]; do file "$d/$1" "$2"; shift 2; done
  git -C "$HOME/$d" add -A && git -C "$HOME/$d" commit -q -m docs
  wsm_repo "$s/docs" "$d" docs "$s"
}

item() { printf -- '---\ntype: item\nid: %s\ntitle: %s\nkind: plan\nstate: %s\n%s---\n\n# %s\n\n%s\n' "$1" "$2" "${3:-ready}" "${5:-}" "$2" "${4:-}"; }

tree() {
  store org org a1b2c3d4e5
  store org/marketing mkt m1m2m3m4m5 items/mkt-br4n-brand-guideline.md "$(item mkt-br4n 'Brand guideline' ready 'The logo and its colours.')"
  store org/tech tech f6g7h8i9j0
  wsm_role org org/docs own
  wsm_role org/marketing org/marketing/docs own org
  wsm_role org/tech org/tech/docs own org
  wsm_role org/product org/docs org org
  local s
  for s in org org/marketing org/tech org/product; do wsm_space "$s" "spaces/$s"; done
  # the top grants marketing the right to demand of every department
  file spaces/org/space.yml 'repositories: []\npolicy: {guard: block, notices: {demand: [org/marketing]}}\n'
  for s in org/marketing org/tech org/product; do file "spaces/$s/space.yml" 'repositories: []\n'; done
  rm -f .cache/chorus/projects.tsv .cache/chorus/stores.tsv
}

# An item of org/tech acting on notice <id>, in state <state>, committed
acts() {
  file spaces/org/tech/docs/items/tech-a1a1-apply-the-brand.md "$(item tech-a1a1 'Apply the brand' "$2" 'The pages follow it.' "refs: [{store: a1b2c3d4e5, id: $1}]\n")"
  git -C spaces/org/tech/docs add -A && git -C spaces/org/tech/docs commit -q -m "tech: the brand"
}

@test "publish: a child's notice with Responsible and Consulted peers, in the top's register, one commit" {
  tree
  cd spaces/org/marketing/docs
  run chorus notice publish --json 'Brand guideline v2' --summary 'Use the new logo from 1 February.' \
    --document mkt-br4n --responsible org/tech --consulted org/product
  [ "$status" -eq 0 ]
  local id; id=$(jf "$output" .result.id)
  [[ "$id" =~ ^org-[0-9a-z]{4}$ ]]
  [ "$(jf "$output" '.result | .state + "|" + .publisher + "|" + .register')" = "final|org/marketing|org" ]
  # in the register (org's docs), the notice and its responses' sidecar, one commit with the trailer
  local reg="$HOME/spaces/org/docs"
  [ -f "$reg/notices/$id.yml" ] && [ -f "$reg/notices/$id.qa.yml" ]
  [ "$(git -C "$reg" log -1 --format=%B)" = "notice $id: Brand guideline v2 (final)"$'\n\n'"Chorus-Item: $id" ]
  [ "$(git -C "$reg" show --name-only --format= HEAD | sort | tr '\n' ' ')" = "notices/$id.qa.yml notices/$id.yml " ]
  [ "$(yq -r '.document.store + ":" + .document.id' "$reg/notices/$id.yml")" = "m1m2m3m4m5:mkt-br4n" ]
  [ "$(yq -r '.raci.accountable[0] + " " + .raci.responsible[0] + " " + .raci.consulted[0] + " " + .audience' "$reg/notices/$id.yml")" = "org/marketing org/tech org/product all" ]
  # the statuses: owed, none given yet
  run chorus notice show "$id" --json
  [ "$status" -eq 0 ]
  [ "$(jf "$output" '[.statuses[] | .space + ":" + .role + ":" + (.status // "-")] | join(",")')" = \
    "org/tech:responsible:pending,org/product:consulted:pending,org/marketing:accountable:-" ]
  [ "$(jf "$output" '.role + "|" + (.pending | tostring)')" = "accountable|2" ]
  # the register's lint is clean
  run chorus lint --warn-ok --repo org/docs
  [ "$status" -eq 0 ]
}

@test "statuses: Consulted respond through the sidecar; Responsible act through an item's refs:" {
  tree
  cd spaces/org/marketing/docs
  local id; id=$(chorus notice publish --json 'Brand guideline v2' --summary 'Use it.' --responsible org/tech --consulted org/product | jq -r .result.id)
  cd "$HOME"
  # product (no docs of its own) owes a response
  run chorus notice list --space org/product --json
  [ "$(jf "$output" '.[0] | .role + "|" + .status + "|" + (.owed | tostring)')" = "consulted|pending|true" ]
  run chorus notice respond "$id" --space org/product --comment 'Fine; the icons need a week.'
  [ "$status" -eq 0 ]
  [ "$(git -C spaces/org/docs log -1 --format=%s)" = "notice $id: org/product (consulted) commented" ]
  [[ "$(git -C spaces/org/docs log -1 --format=%B)" == *"Chorus-Item: $id"* ]]
  run chorus notice list --space org/product --json
  [ "$(jf "$output" '.[0] | .status + "|" + (.owed | tostring)')" = "commented|false" ]
  # tech acknowledges, then acts: an item of its own whose refs: names the notice
  run chorus notice respond "$id" --space org/tech
  [ "$(chorus notice list --space org/tech --json | jq -r '.[0].status')" = acknowledged ]
  acts "$id" ready
  run chorus notice show "$id" --space org/tech --json
  [ "$(jf "$output" '[.statuses[] | .space + ":" + (.status // "-")] | join(",")')" = "org/tech:acting,org/product:commented,org/marketing:-" ]
  [ "$(jf "$output" '.statuses[0].items[0] | .id + "|" + .state')" = "tech-a1a1|ready" ]
  [ "$(jf "$output" '[.uptake[] | .id + "@" + .store] | join(",")')" = "tech-a1a1@tech" ]
  acts "$id" done
  [ "$(chorus notice show "$id" --space org/tech --json | jq -r '.statuses[0].status')" = done ]
  # the item's own refs: resolve to the notice (lint), and its show names it
  run chorus lint --warn-ok --repo org/tech/docs
  [ "$status" -eq 0 ]
  run chorus show tech-a1a1 --repo org/tech/docs --json
  [ "$(jf "$output" '.refs[0] | .id + "|" + .type + "|" + .title')" = "$id|notice|Brand guideline v2" ]
  # the text view
  run chorus notice show "$id" --space org/tech
  [[ "$output" == *"  - responsible  org/tech  done  (tech-a1a1 done)"* ]]
  [[ "$output" == *'  - consulted  org/product  commented  "Fine; the icons need a week."'* ]]
  # the sidecar is the panel's: --question answers it too
  run chorus notice respond "$id" --space org/product --question Q2 --comment -
  [ "$(chorus notice show "$id" --space org/product --json | jq -r '.statuses[1].status')" = acknowledged ]
  # a space that owes nothing has nothing to respond to
  run chorus notice respond "$id" --space org
  [ "$status" -eq 1 ] && [[ "$output" == *"is not Responsible or Consulted"* ]]
}

@test "who may publish: anyone informs; demanding needs authority (an ancestor) or a policy grant" {
  tree
  # tech is not above marketing, and nothing grants it: refused, nothing written
  run chorus notice publish 'Use our API' --summary 'x' --space org/tech --responsible org/marketing
  [ "$status" -eq 1 ]
  [[ "$output" == *"org/tech may not name org/marketing Responsible or Consulted"* ]]
  [ ! -d spaces/org/docs/notices ]
  # informing is anyone's
  run chorus notice publish 'Our API is up' --summary 'x' --space org/tech --informed org/marketing
  [ "$status" -eq 0 ]
  # an ancestor may demand of anyone below it
  run chorus notice publish 'Quarterly plans' --summary 'x' --space org --responsible org/tech,org/marketing --consulted org/product
  [ "$status" -eq 0 ]
  # a grant in the target's own policy (or one above it)
  file spaces/org/marketing/space.yml 'repositories: []\npolicy: {notices: {demand: [org/tech]}}\n'
  run chorus notice publish 'Use our API' --summary 'x' --space org/tech --consulted org/marketing
  [ "$status" -eq 0 ]
  # a space named twice, or no such space: usage
  run chorus notice publish 'x' --summary 'x' --space org --responsible org/tech --consulted org/tech
  [ "$status" -eq 64 ]
  run chorus notice publish 'x' --summary 'x' --space org --informed org/nowhere
  [ "$status" -eq 1 ] && [[ "$output" == *"org/nowhere: no such space"* ]]
}

@test "the register in order; in force: final, not superseded or expired, visible to the asker" {
  tree
  local v1 v2 old tech
  # published in this order, a minute apart (the register's order is publication's)
  old=$(CHORUS_NOW=1798675200 chorus notice publish --json 'Holiday logo' --summary 'For December.' --space org/marketing --expires 2027-01-01 | jq -r .result.id)
  v1=$(CHORUS_NOW=$(( CHORUS_NOW - 180 )) chorus notice publish --json 'Brand guideline' --summary 'v1' --space org/marketing | jq -r .result.id)
  tech=$(CHORUS_NOW=$(( CHORUS_NOW - 120 )) chorus notice publish --json 'Deploy freeze' --summary 'Tech only.' --space org --audience org/tech | jq -r .result.id)
  # a proposal supersedes v1 only once it is final
  v2=$(CHORUS_NOW=$(( CHORUS_NOW - 60 )) chorus notice publish --json 'Brand guideline v2' --summary 'v2' --space org/marketing --supersedes "$v1" --comment-by 2027-01-20 --consulted org/product | jq -r .result.id)
  run chorus notice list --space org/product --json
  [ "$(jf "$output" '[.[] | .id + ":" + .state] | join(",")')" = "$old:expired,$v1:final,$tech:final,$v2:proposed" ]
  [ "$(jf "$output" '[.[] | select(.in_force) | .id] | join(",")')" = "$v1" ]
  # visibility: a notice to tech is in force for tech, and for the top above it; not for a peer
  [ "$(chorus notice list --space org/tech --in-force --json | jq -r 'map(.id) | join(",")')" = "$v1,$tech" ]
  [ "$(chorus notice list --space org --in-force --json | jq -r 'map(.id) | join(",")')" = "$v1,$tech" ]
  # held while the comment period is open and product has not answered
  run chorus notice final "$v2" --space org/marketing
  [ "$status" -eq 1 ] && [[ "$output" == *"held until 2027-01-20: org/product (Consulted)"* ]]
  # only the publisher (or a space above it) makes it final
  chorus notice respond "$v2" --space org/product
  run chorus notice final "$v2" --space org/tech
  [ "$status" -eq 1 ] && [[ "$output" == *"is org/marketing's"* ]]
  run chorus notice final "$v2" --space org/marketing
  [ "$status" -eq 0 ]
  run chorus notice list --space org/product --json
  [ "$(jf "$output" '[.[] | .id + ":" + .state] | join(",")')" = "$old:expired,$v1:superseded,$tech:final,$v2:final" ]
  [ "$(jf "$output" '[.[] | select(.in_force) | .id] | join(",")')" = "$v2" ]
  [ "$(jf "$output" ".[1].superseded_by | join(\",\")")" = "$v2" ]
  # before its expiry the old one was in force
  [ "$(CHORUS_NOW=1798675200 chorus notice list --space org/product --json | jq -r --arg o "$old" '.[] | select(.id == $o) | .state')" = final ]
  # a withdrawal: the publisher's, kept in the register, out of force
  run chorus notice withdraw "$v2" --space org/tech
  [ "$status" -eq 1 ]
  run chorus notice withdraw "$v2" --space org/marketing --reason 'v3 is coming'
  [ "$status" -eq 0 ]
  run chorus notice list --space org/product --state withdrawn
  [ "${#lines[@]}" -eq 1 ] && [[ "${lines[0]}" == "$v2"$'\t'withdrawn* ]]
  # the table: ID STATE DATE PUBLISHER ROLE STATUS TITLE; v1 in force again (what superseded it is withdrawn)
  run chorus notice list --space org/product
  [ "${lines[1]}" = "$v1"$'\t'"final"$'\t'"2027-01-05"$'\t'"org/marketing"$'\t'"-"$'\t'"-"$'\t'"Brand guideline" ]
  # lint: the register clean; a notice written by hand that is wrong is found
  run chorus lint --warn-ok --repo org/docs
  [ "$status" -eq 0 ]
  file spaces/org/docs/notices/org-zzzz.yml 'type: notice\nid: org-zzzz\ntitle: x\nstate: superseded\nsupersedes: org-nope\n'
  run chorus lint --repo org/docs --json
  [ "$status" -eq 1 ]
  [ "$(jf "$output" '[.[] | select(.rule == "notice") | .message] | join("|")')" = \
    "published_at: missing|publisher: missing|state: superseded: one of proposed, final, withdrawn (superseded and expired are read, not written)|summary: missing|supersedes: org-nope: no notice of this register" ]
}

@test "search finds notices; the brief names what is in force; the url is the register's page" {
  tree
  local id
  id=$(chorus notice publish --json 'Brand guideline' --summary 'The typeface is Inter.' --space org/marketing | jq -r .result.id)
  run chorus search typeface --repo org/tech/docs --json
  [ "$status" -eq 0 ]
  [ "$(jf "$output" '[.[] | .type + ":" + .ref + ":" + .store] | join(",")')" = "notice:$id:org" ]
  run chorus brief spaces/org/tech/docs
  [[ "$output" == *"what is in force from the register first: chorus notice list --in-force."* ]]
  run chorus brief spaces/org/docs
  [[ "$output" == *"- It keeps the register: what is in force, read first: chorus notice list --in-force."* ]]
  CHORUS_UI_URL=http://ui.test run chorus notice show "$id" --space org/tech --url
  [ "$output" = "http://ui.test/register/$id?repo=org/docs" ]
  # an empty register says so; its list is []
  run chorus notice list --space org/tech --in-force --state proposed --json
  [ "$output" = "[]" ]
}

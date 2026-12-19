#!/usr/bin/env bats
# An organisation end to end (anfs-kkeka): steps 1-4 of anfs-ici0c (docs stores and policy, the
# tree's inherited reads, references and backlinks, the register) over an LGAT-shaped tree
# (fixtures/org-tree.bash): lgat (docs, the register), lgat/technical (its own docs; rails and
# solana), lgat/marketing (no docs: lgat's; website), lgat/product (its own docs).
# Run: bats packages/chorus/tests/org.bats </dev/null

load helper
load fixtures/org-tree
bats_require_minimum_version 1.5.0
setup() {
  chorus_setup
  # 2027-01-05 12:00 UTC
  export CHORUS_NOW=1799150400
  org_tree
}

T=spaces/lgat/technical M=spaces/lgat/marketing

# Marketing's brand guideline v1: the doc in lgat's store, technical Responsible, product
# Consulted, open for comment; its id into V1
publish_v1() {
  V1=$(cd "$HOME/$M/website" && chorus notice publish --json 'Brand guideline v1' --summary 'The logo, its colours, Inter.' \
    --document "{store: $ORG_LGAT_ID, id: guides/brand-guideline.md}" \
    --responsible lgat/technical --consulted lgat/product --comment-by 2027-01-20 | jq -r .result.id)
  [[ "$V1" =~ ^lgat-[0-9a-z]{4}$ ]]
}

# technical's item acting on notice <id>, in <state>, committed
tech_acts() {
  file "$T/docs/items/tech-b4nd-apply-the-brand.md" "$(org_item tech-b4nd 'Apply the brand' "$2" 'The Rails pages follow it.' "refs: [{store: $ORG_LGAT_ID, id: $1}]\n")"
  git -C "$T/docs" add -A && git -C "$T/docs" commit -q -m "tech: the brand ($2)"
}

statuses() { chorus notice show "$1" --space "${2:-lgat}" --json | jq -r '[.statuses[] | .space + ":" + (.status // "-")] | join(",")'; }

@test "governance by nearest store: technical's repos by technical's store, marketing's website by lgat's" {
  local r
  for r in rails solana; do
    run chorus check --json "$T/$r/f"
    [ "$(jf "$output" '.project + "|" + .verdict')" = "tech|block" ]
  done
  run chorus check --json "$M/website/f"
  [ "$(jf "$output" '.project + "|" + .verdict')" = "lgat|block" ]
  # a branch is free in both
  git -C "$M/website" checkout -q -b work
  run chorus check --json "$M/website/f"
  [ "$(jf "$output" '.project + "|" + .verdict')" = "lgat|allowed" ]
  # the stores: technical and product under lgat; marketing has none
  run chorus store list --json
  [ "$(jf "$output" '[.[] | .store + "<" + (.up // "-")] | join(",")')" = "lgat<-,prod<lgat,tech<lgat" ]
}

@test "inherited reads: technical reads lgat's items; marketing's brief and orientation name lgat" {
  cd "$T/rails"
  run chorus list --up --json
  [ "$(jf "$output" '[.[] | .id + "@" + .store] | join(",")')" = "tech-r41l@tech,lgat-v1s0@lgat" ]
  run chorus show lgat-v1s0 --json
  [ "$status" -eq 0 ] && [ "$(jf "$output" '.title + "|" + .path')" = "The company vision|$HOME/spaces/lgat/docs/items/lgat-v1s0-the-company-vision.md" ]
  run chorus search vision --json
  [ "$(jf "$output" '[.[] | select(.type == "item") | .ref + "@" + .store] | sort | join(",")')" = "lgat-v1s0@lgat,tech-r41l@tech" ]
  run chorus search typeface --json
  [ "$(jf "$output" '[.[] | .type + ":" + .ref + "@" + .store] | join(",")')" = "doc:guides/brand-guideline.md@lgat" ]
  # marketing: its brief is lgat's store; orient's first steps (in force, the store) are lgat's
  cd "$HOME/$M/website"
  run chorus brief
  [ "${lines[0]}" = "chorus: this is lgat, the docs store of space lgat, which chorus manages (level block)." ]
  run chorus notice list --in-force --json
  [ "$status" -eq 0 ] && [ "$output" = "[]" ]
  run chorus store show lgat --json
  [ "$(jf "$output" '.space + "|" + (.repos | map(.id) | tostring)')" = 'lgat|["lgat/marketing/website"]' ]
  run chorus list --up --json
  [ "$(jf "$output" '[.[] | .id + "@" + .store] | join(",")')" = "lgat-v1s0@lgat" ]
}

@test "a reference and its backlink: technical's item refs lgat's; chorus show on lgat's names it" {
  run chorus show tech-r41l --repo lgat/technical/docs --json
  [ "$(jf "$output" '.refs[0] | .id + "@" + .store + ":" + .via + ":" + (.resolved | tostring)')" = "lgat-v1s0@lgat:refs:true" ]
  run chorus show lgat-v1s0 --repo lgat/docs --json
  [ "$(jf "$output" '[.backlinks[] | .id + "@" + .store + ":" + .via] | join(",")')" = "tech-r41l@tech:refs" ]
  run chorus show lgat-v1s0 --repo lgat/docs
  [[ "$output" == *"Backlinks:"*"tech-r41l"*"The Rails app"* ]]
  run chorus lint --warn-ok --repo lgat/technical/docs
  [ "$status" -eq 0 ]
}

@test "a notice and its responses: marketing demands, product responds, it goes final, technical acts" {
  publish_v1
  local reg="$HOME/spaces/lgat/docs"
  [ -f "$reg/notices/$V1.yml" ]
  [ "$(yq -r '.publisher + "|" + .state + "|" + .document.store + ":" + .document.id' "$reg/notices/$V1.yml")" = \
    "lgat/marketing|proposed|$ORG_LGAT_ID:guides/brand-guideline.md" ]
  [ "$(statuses "$V1")" = "lgat/technical:pending,lgat/product:pending,lgat/marketing:-" ]
  # held for product's response
  run chorus notice final "$V1" --space lgat/marketing
  [ "$status" -eq 1 ] && [[ "$output" == *"lgat/product (Consulted)"* ]]
  # product (its own docs directory asks) responds; marketing makes it final
  (cd "$HOME/spaces/lgat/product/docs" && chorus notice respond "$V1" --comment 'Fine; the icons need a week.')
  [ "$(statuses "$V1")" = "lgat/technical:pending,lgat/product:commented,lgat/marketing:-" ]
  run chorus notice final "$V1" --space lgat/marketing
  [ "$status" -eq 0 ]
  [ "$(yq -r .state "$reg/notices/$V1.yml")" = final ]
  # technical acts: an item whose refs: name the notice
  tech_acts "$V1" ready
  [ "$(statuses "$V1")" = "lgat/technical:acting,lgat/product:commented,lgat/marketing:-" ]
  tech_acts "$V1" done
  [ "$(statuses "$V1")" = "lgat/technical:done,lgat/product:commented,lgat/marketing:-" ]
  run chorus show tech-b4nd --repo lgat/technical/docs --json
  [ "$(jf "$output" '.refs[0] | .id + "|" + .type + "|" + .title')" = "$V1|notice|Brand guideline v1" ]
  # the notice's document resolves to lgat's guide
  run chorus notice show "$V1" --space lgat/technical
  [[ "$output" == *"guides/brand-guideline.md"* ]]
  # a space made after it was published (sales: no docs, lgat's) sees it in force
  org_space lgat/sales
  run chorus notice list --space lgat/sales --in-force --json
  [ "$(jf "$output" '[.[] | .id + ":" + .state + ":" + .role] | join(",")')" = "$V1:final:" ]
  cd "$HOME/spaces/lgat/sales"
  run chorus notice list --in-force --json
  [ "$(jf "$output" '[.[] | .id + "|" + .asker] | join(",")')" = "$V1|lgat/sales" ]
  # and its brief (orient's first step) is lgat's, read from its directory
  run chorus brief
  [ "${lines[0]}" = "chorus: this is lgat, the docs store of space lgat, which chorus manages (level block)." ]
  [[ "$output" == *"space lgat/sales, which has no docs store of its own"* ]]
  run chorus lint --warn-ok --repo lgat/docs
  [ "$status" -eq 0 ]
}

@test "supersession: v2 supersedes v1; in force is v2 alone" {
  publish_v1
  chorus notice respond "$V1" --space lgat/product
  chorus notice final "$V1" --space lgat/marketing
  local v2
  v2=$(CHORUS_NOW=$(( CHORUS_NOW + 60 )) chorus notice publish --json 'Brand guideline v2' --summary 'The new logo.' \
    --space lgat/marketing --supersedes "$V1" --document "$ORG_LGAT_ID:guides/brand-guideline.md" \
    --responsible lgat/technical | jq -r .result.id)
  run chorus notice list --space lgat/sales --json
  [ "$status" -eq 1 ]
  org_space lgat/sales
  run chorus notice list --space lgat/sales --json
  [ "$(jf "$output" '[.[] | .id + ":" + .state] | join(",")')" = "$V1:superseded,$v2:final" ]
  local s
  for s in lgat lgat/technical lgat/marketing lgat/product lgat/sales; do
    [ "$(chorus notice list --space "$s" --in-force --json | jq -r 'map(.id) | join(",")')" = "$v2" ]
  done
}

@test "a split: marketing gains its own docs; the website moves to it, references hold, the register stays lgat's" {
  publish_v1
  chorus notice respond "$V1" --space lgat/product
  chorus notice final "$V1" --space lgat/marketing
  git -C "$M/website" commit -q --allow-empty -m "website: the vision page" -m "Chorus-Item: lgat-v1s0"
  org_own_docs lgat/marketing mkt "$ORG_MKT_ID" \
    items/mkt-l0g0-the-new-logo.md "$(org_item mkt-l0g0 'The new logo' ready 'Per the guideline.' "refs: [{store: $ORG_LGAT_ID, id: guides/brand-guideline.md}, {store: $ORG_LGAT_ID, id: $V1}]\n")"
  # governance moved: the website is marketing's store's now
  run chorus check --json "$M/website/f"
  [ "$(jf "$output" '.project + "|" + .verdict')" = "mkt|block" ]
  run chorus brief "$M/website"
  [ "${lines[0]}" = "chorus: this is mkt, the docs store of space lgat/marketing, which chorus manages (level block)." ]
  run chorus store list --json
  [ "$(jf "$output" '[.[] | .store + "<" + (.up // "-")] | join(",")')" = "lgat<-,mkt<lgat,prod<lgat,tech<lgat" ]
  # the references: marketing's new item to lgat's doc and notice, the old ones still resolve
  run chorus show mkt-l0g0 --repo lgat/marketing/docs --json
  [ "$(jf "$output" '[.refs[] | .id + "@" + .store + ":" + (.resolved | tostring)] | join(",")')" = \
    "guides/brand-guideline.md@lgat:true,$V1@lgat:true" ]
  run chorus show tech-r41l --repo lgat/technical/docs --json
  [ "$(jf "$output" '.refs[0] | .id + ":" + (.resolved | tostring)')" = "lgat-v1s0:true" ]
  (cd "$HOME/$M/website" && chorus show lgat-v1s0 --json) > "$BATS_TEST_TMPDIR/show.json"
  [ "$(jq -r '.path' "$BATS_TEST_TMPDIR/show.json")" = "$HOME/spaces/lgat/docs/items/lgat-v1s0-the-company-vision.md" ]
  run chorus lint --warn-ok --repo lgat/marketing/docs
  [ "$status" -eq 0 ]
  # the register is still lgat's: marketing's notices, and its next one, are there
  cd "$HOME/$M/docs"
  run chorus notice list --json
  [ "$(jf "$output" '[.[] | .id + "@" + .register] | join(",")')" = "$V1@lgat" ]
  run chorus notice publish --json 'Brand guideline v2' --summary 'v2' --supersedes "$V1" --responsible lgat/technical
  [ "$status" -eq 0 ] && [ "$(jf "$output" .result.register)" = lgat ]
  [ -f "$HOME/spaces/lgat/docs/notices/$(jf "$output" .result.id).yml" ]
  [ ! -d "$HOME/$M/docs/notices" ]
}

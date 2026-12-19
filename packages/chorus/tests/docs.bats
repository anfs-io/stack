#!/usr/bin/env bats
# chorus format 2.1: a source's documents (FORMAT.md 2.9): typed by front matter or by their place,
# chorus docs and decisions, show <path> with both directions of every relation, an item's and a
# unit's documents, the 2.1 lint rules (opt-in), new doc, new item --attach, migrate --to 2.1, and
# chorus.yml's docs: (adr: its alias). The fixture is project acme's (prefix acme).
# Run: bats packages/chorus/tests/docs.bats </dev/null

load helper

item() { file "docs/items/$1.md" "---\ntype: item\n$2---\n\n${3:-}"; }

setup() {
  chorus_setup
  git init -q -b main "$HOME/docs"
  file docs/README.md "# Docs\n\nchorus-format: 2.1\n"
  file docs/units/alpha.md "---\ntype: unit\nid: alpha\nobjective: The first unit\nstate: active\n---\n\n# Alpha\n\nWhat alpha is.\n\n## Decisions\n\n### D1. Files, not a database\n\n*Decided 2026-12-01 by human:person.*\n\n### D2. Plain files\n\n*Decided 2026-12-10 by human:person; supersedes D1.*\n"
  file docs/units/beta.md "---\ntype: unit\nid: beta\nobjective: The second\nstate: idea\n---\n\n# Beta\n\n## Decisions (with the person, 2026-11-20)\n\n1. **Beta waits.** Not before alpha.\n"
  item acme-k3q7-build-the-one "id: acme-k3q7\ntitle: Build the one\nkind: plan\nstate: ready\nunit: alpha\n" "# One\n\nThe rules: [the standard](../standards/files.md).\n"
  item acme-x9z2-two "id: acme-x9z2\ntitle: Two\nkind: idea\nstate: draft\nunit: beta\n"
  file docs/items/acme-k3q7-build-the-one.research.md "---\ntype: research\ndate: 2026-12-02\ndescription: \"Files win: three tools agree.\"\n---\n\n# Research: one\n"
  file docs/items/acme-k3q7-build-the-one.review.md "# Review of one\n"
  file docs/items/acme-k3q7-build-the-one.log.md "## 2026-12-15\n\nStarted.\n"
  file docs/adr/acme-001-files.md "---\ntype: adr\ntitle: Files\ndate: 2026-12-03\nstatus: superseded\n---\n\n# ADR acme-001: Files\n"
  file docs/adr/acme-002-plain-files.md "---\ntype: adr\ntitle: Plain files\ndate: 2026-12-11\nstatus: accepted\nsupersedes: [adr/acme-001-files.md]\nunit: alpha\n---\n\n# ADR acme-002: Plain files\n"
  file docs/standards/files.md "---\ntype: standard\ntitle: Files\nunit: alpha\ndecisions: [adr/acme-002-plain-files.md, units/alpha.md#d2]\nitems: [acme-k3q7]\ndescription: How files are named.\n---\n\n# Files\n\nFor builders: how files are named.\n"
  file docs/notes/idea.md "---\ntype: note\ntitle: An idea\ntags: [proposal]\n---\n\n# An idea\n"
  git -C "$HOME/docs" add -A && git -C "$HOME/docs" commit -qm init
  project acme "source: {type: chorus, path: ~/docs}\nrepos: []\nprefix: acme\n"
  cd "$HOME/docs"
  chorus units sync >/dev/null
  git -C "$HOME/docs" commit -qam sync
}

@test "docs: every document, typed by front matter or by its place; logs only when asked; --json's keys" {
  run chorus docs
  [ "$status" -eq 0 ]
  [[ "$output" == *$'items/acme-k3q7-build-the-one.research.md\tresearch\t2026-12-02\t-\talpha\tResearch: one'* ]]
  # an attachment with no front matter: its part name types it, its item gives its unit
  [[ "$output" == *$'items/acme-k3q7-build-the-one.review.md\treview\t-\t-\talpha\tReview of one'* ]]
  [[ "$output" == *$'standards/files.md\tstandard\t-\t-\talpha\tFiles'* ]]
  [[ "$output" != *".log.md"* ]]
  run chorus docs --type log
  [[ "$output" == *$'items/acme-k3q7-build-the-one.log.md\tlog'* ]]
  run chorus docs --type review,research --json
  [ "$(jf "$output" 'length')" = 2 ]
  [ "$(jf "$output" 'map(select(.type == "research"))[0] | "\(.description) \(.attached_to) \(.attached_kind) \(.typed)"')" = "Files win: three tools agree. acme-k3q7 item true" ]
  [ "$(jf "$output" 'map(select(.type == "review"))[0].typed')" = false ]
  run chorus docs --json
  [ "$(jf "$output" 'map(select(.path == "adr/acme-001-files.md"))[0] | "\(.superseded_by) \(.frozen)"')" = '["adr/acme-002-plain-files.md"] false' ]
  [ "$(jf "$output" 'map(select(.path == "adr/acme-002-plain-files.md"))[0] | "\(.justifies) \(.frozen)"')" = '["standards/files.md"] true' ]
  [ "$(jf "$output" 'map(select(.path == "standards/files.md"))[0] | "\(.linked_from) \(.items) \(.updated != null)"')" = '["items/acme-k3q7-build-the-one.md"] ["acme-k3q7"] true' ]
}

@test "show <path>: a document's fields and both directions of every relation; an item's and a unit's documents" {
  run chorus show standards/files.md --json
  [ "$status" -eq 0 ]
  [ "$(jf "$output" '"\(.kind) \(.type) \(.unit) \(.description)"')" = "document standard alpha How files are named." ]
  [ "$(jf "$output" '.decisions | join(" ")')" = "adr/acme-002-plain-files.md units/alpha.md#d2" ]
  [ "$(jf "$output" '.linked_from | join(" ")')" = "items/acme-k3q7-build-the-one.md" ]
  [[ "$(jf "$output" '.body')" == "# Files"* ]]
  run chorus show adr/acme-001-files.md
  [[ "$output" == *"Superseded by:"*"adr/acme-002-plain-files.md"* ]]
  run chorus show "$HOME/docs/adr/acme-002-plain-files.md" --json
  [ "$(jf "$output" '"\(.status) \(.frozen) \(.supersedes) \(.justifies)"')" = 'accepted true ["adr/acme-001-files.md"] ["standards/files.md"]' ]
  # an item's attachment is shown as the document it is
  run chorus show items/acme-k3q7-build-the-one.research.md --json
  [ "$(jf "$output" '"\(.kind) \(.type) \(.attached_to)"')" = "document research acme-k3q7" ]
  run chorus show acme-k3q7 --json
  [ "$(jf "$output" '.documents | map("\(.path) \(.type) \(.relation)") | sort | join(", ")')" = "items/acme-k3q7-build-the-one.research.md research attached, items/acme-k3q7-build-the-one.review.md review attached, standards/files.md standard names" ]
  run chorus show alpha --json
  [ "$(jf "$output" '.documents | map(.path) | sort | join(" ")')" = "adr/acme-002-plain-files.md items/acme-k3q7-build-the-one.research.md items/acme-k3q7-build-the-one.review.md standards/files.md" ]
  [[ "$(jf "$output" '.body')" == *"What alpha is."* ]]
  run chorus show nope/x.md
  [ "$status" -eq 1 ]
}

@test "decisions: every ADR and every unit's D<n> (and a numbered list's), newest first; superseded ones said" {
  run chorus decisions
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$(printf '2026-12-11\tacme-002-plain-files\taccepted\talpha\tPlain files')" ]
  [ "${lines[1]}" = "$(printf '2026-12-10\tD2\taccepted\talpha\tPlain files')" ]
  [ "${lines[2]}" = "$(printf '2026-12-03\tacme-001-files\tsuperseded\t-\tFiles')" ]
  [ "${lines[3]}" = "$(printf '2026-12-01\tD1\tsuperseded\talpha\tFiles, not a database')" ]
  [ "${lines[4]}" = "$(printf '2026-11-20\tD1\taccepted\tbeta\tBeta waits')" ]
  run chorus decisions --json
  [ "$(jf "$output" 'map(select(.ref == "units/alpha.md#d2"))[0] | "\(.kind) \(.supersedes) \(.justifies) \(.line)"')" = 'unit ["units/alpha.md#d1"] ["standards/files.md"] 18' ]
  [ "$(jf "$output" 'map(select(.ref == "units/alpha.md#d1"))[0].superseded_by | tojson')" = '["units/alpha.md#d2"]' ]
}

@test "lint 2.1: clean; then doc-type, doc-required, enum, ref, untyped, superseded and field; a 2.0 source is not asked" {
  run chorus lint
  [ "$status" -eq 0 ]
  [[ "$output" == *"chorus format 2.1, clean (2 units, 2 items, 6 documents)"* ]]
  file docs/adr/acme-003-x.md "---\ntype: note\ntitle: X\n---\n\n# X\n"
  file docs/notes/bad.md "---\ntype: standard\ntitle: Bad\nstatus: final\nunit: nope\nitems: [acme-zzzz]\ndecisions: [units/alpha.md#d9]\ncolour: red\nx-mine: 1\n---\n\n# Bad\n"
  file docs/notes/odd.md "---\ntype: canon\n---\n\nNo heading.\n"
  file docs/notes/plain.md "# Plain\n"
  file docs/items/acme-k3q7-build-the-one.findings.md "---\ntype: research\nstatus: draft\n---\n\n# F\n"
  sed -i.bak 's/^status: superseded$/status: superseded/; s/^supersedes: .*$//' adr/acme-002-plain-files.md && rm -f adr/*.bak
  run chorus lint
  [ "$status" -eq 1 ]
  [[ "$output" == *$'adr/acme-003-x.md\t1\tdoc-type\terror\ttype: note in adr/'* ]]
  [[ "$output" == *$'notes/bad.md\t1\tdoc-type\terror\ttype: standard outside standards/'* ]]
  [[ "$output" == *$'notes/odd.md\t1\tdoc-type\twarning\ttype: canon is none'* ]]
  [[ "$output" == *$'notes/odd.md\t1\tdoc-required\twarning\tno title and no # heading'* ]]
  [[ "$output" == *$'items/acme-k3q7-build-the-one.findings.md\t1\tdoc-type\twarning\ttype: research, and its part name says findings'* ]]
  [[ "$output" == *$'items/acme-k3q7-build-the-one.findings.md\t1\tdoc-required\twarning\tno date'* ]]
  [[ "$output" == *$'items/acme-k3q7-build-the-one.findings.md\t1\tenum\twarning\tstatus: a research has none'* ]]
  [[ "$output" == *$'notes/bad.md\t1\tenum\terror\tstatus: final is not one of draft stable deprecated'* ]]
  [[ "$output" == *$'notes/bad.md\t1\tref\terror\tunit: nope is no unit'* ]]
  [[ "$output" == *$'notes/bad.md\t1\tref\terror\titems: acme-zzzz is no item'* ]]
  [[ "$output" == *$'notes/bad.md\t1\tref\terror\tdecisions: units/alpha.md#d9'* ]]
  [[ "$output" == *$'notes/bad.md\t1\tfield\twarning\tunknown field: colour'* ]]
  [[ "$output" != *"x-mine"* ]]
  [[ "$output" == *$'notes/plain.md\t1\tuntyped\twarning'* ]]
  [[ "$output" == *$'adr/acme-001-files.md\t1\tsuperseded\twarning\tstatus: superseded, and no document'* ]]
  # a project's own type and its words (chorus.yml docs:)
  printf 'docs:\n  types: [canon]\n  status: {canon: [ground-truth, draft]}\n' >> chorus.yml
  run chorus lint
  [[ "$output" != *"type: canon is none"* ]]
  # 2.0: none of it
  sed -i.bak 's/^chorus-format: 2.1$/chorus-format: 2/' README.md && rm -f README.md.bak
  run chorus lint --json
  [ "$(jf "$output" 'map(select(.rule | test("^doc-|untyped|superseded"))) | length')" = 0 ]
}

@test "lint 2.1: an accepted ADR's body changed after the source declared 2.1 is frozen" {
  run chorus lint
  [ "$status" -eq 0 ]
  printf '\nA later thought.\n' >> adr/acme-002-plain-files.md
  run chorus lint
  [ "$status" -eq 2 ]
  [[ "$output" == *$'adr/acme-002-plain-files.md\t1\tfrozen\twarning'* ]]
  # its status may change: not an edit of its body
  git checkout -q adr/acme-002-plain-files.md
  sed -i.bak 's/^status: accepted$/status: deprecated/' adr/acme-002-plain-files.md && rm -f adr/*.bak
  run chorus lint
  [[ "$output" != *frozen* ]]
}

@test "new doc: an ADR numbered past the highest, status proposed; a standard at standards/; the project's pattern" {
  export CHORUS_NOW=1797264000 TZ=UTC
  run chorus new doc --type adr "Sessions are leases"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "~/docs/adr/acme-003-sessions-are-leases.md" ]
  [ "$(sed -n 1,6p adr/acme-003-sessions-are-leases.md)" = "$(printf -- '---\ntype: adr\ntitle: "Sessions are leases"\ndate: 2026-12-14\nstatus: proposed\n---')" ]
  grep -q '^## Decision Outcome$' adr/acme-003-sessions-are-leases.md
  run chorus new doc --type standard --unit alpha --items acme-k3q7 --description "How ids are made." "Ids"
  [ "${lines[0]}" = "~/docs/standards/ids.md" ]
  grep -q '^status: draft$' standards/ids.md && grep -q '^unit: alpha$' standards/ids.md && grep -q '^items: \[acme-k3q7\]$' standards/ids.md
  run chorus new doc --type report "x"
  [ "$status" -eq 64 ]
  run chorus new doc --type standard --unit nope "y"
  [ "$status" -eq 1 ]
  # a project whose ADRs are published under their own names (docs.adr, adr: its alias)
  printf 'docs:\n  adr: {dir: adrs, pattern: "[0-9][0-9][0-9][0-9]-*.md"}\n' >> chorus.yml
  mkdir adrs && printf '# 8\n' > adrs/0008-sessions.md
  run chorus new doc --type adr "Next one"
  [ "${lines[0]}" = "~/docs/adrs/0009-next-one.md" ]
  run chorus lint --json
  [ "$(jf "$output" 'map(select(.file == "adrs/0008-sessions.md" and .rule == "untyped")) | length')" = 1 ]
}

@test "new item --attach: a typed attachment of an item, its front matter (type, date, description)" {
  export CHORUS_NOW=1797264000 TZ=UTC
  run chorus new item --attach review acme-x9z2 "Two holds up: one gap."
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "~/docs/items/acme-x9z2-two.review.md" ]
  [ "$(sed -n 1,5p items/acme-x9z2-two.review.md)" = "$(printf -- '---\ntype: review\ndate: 2026-12-14\ndescription: "Two holds up: one gap."\n---')" ]
  run chorus new item --attach review acme-x9z2
  [ "$status" -eq 73 ]
  run chorus new item --attach log acme-x9z2
  [ "$status" -eq 64 ]
  run chorus new item --attach research acme-nope
  [ "$status" -eq 1 ]
  run chorus lint
  [ "$status" -eq 0 ]
}

@test "migrate --to 2.1: front matter in place, ADRs from their lines, legacy status mapped; --move with links; idempotent" {
  file docs/README.md "# Docs\n\nchorus-format: 2\n"
  file docs/adr/acme-003-old.md "# ADR acme-003: Old style\n\n**Status:** Accepted\n**Date:** 2026-11-02\n**Deciders:** Ann, Bob\n\n## Context\n\nOld.\n"
  file docs/notes/eval.md "---\nobjective: Decide on X\nstatus: in progress (half)\n---\n\n# X: an evaluation (2026-10-04)\n\nBody.\n"
  file docs/notes/rules.md "# Rules\n\nFor builders.\n"
  file docs/notes/rules/part.md "# A part of rules, untyped\n"
  file docs/items/acme-x9z2-two.critique.md "---\nstatus: review\n---\n\n# Critique\n\nWritten 2026-12-05.\n"
  file docs/notes/links.md "---\ntype: note\n---\n\n# Links\n\nSee [rules](rules.md) and \`notes/rules.md\`.\n"
  git add -A && git commit -qm more
  run chorus migrate --to 2.1 -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"adr/acme-003-old.md"*"would write"*"type adr, title, date 2026-11-02, status accepted, decision-makers"* ]]
  [ -z "$(git status --porcelain)" ]
  run chorus migrate --to 2.1 --commit --trailer "Chorus-Item: acme-k3q7"
  [ "$status" -eq 0 ]
  [ -z "$(git status --porcelain)" ]
  git log -1 --format=%B | grep -q '^Chorus-Item: acme-k3q7$'
  [ "$(sed -n 1,8p adr/acme-003-old.md)" = "$(printf -- '---\ntype: adr\ntitle: "ADR acme-003: Old style"\ndate: 2026-11-02\nstatus: accepted\ndecision-makers: ["Ann, Bob"]\n---\n')" ]
  grep -q '^\*\*Status:\*\* Accepted$' adr/acme-003-old.md
  [ "$(sed -n 1,6p notes/eval.md)" = "$(printf -- '---\ntype: note\ntitle: "X: an evaluation (2026-10-04)"\nstatus: draft\ndescription: Decide on X\n---')" ]
  [ "$(sed -n 1,5p items/acme-x9z2-two.critique.md)" = "$(printf -- '---\ntype: review\ndate: 2026-12-05\n---\n')" ]
  head -1 notes/rules/part.md | grep -q '^# A part'
  grep -q '^chorus-format: 2.1$' README.md
  run chorus lint
  [ "$status" -eq 0 ]
  # a note retyped a standard moves to standards/ with --move, links to it rewritten
  sed -i.bak 's/^type: note$/type: standard/' notes/rules.md && rm -f notes/*.bak && git commit -qam "rules: a standard"
  run chorus migrate --to 2.1 --move --commit
  [ "$status" -eq 0 ]
  [ -f standards/rules.md ] && [ ! -f notes/rules.md ]
  grep -q '\[rules\](../standards/rules.md)' notes/links.md
  grep -q '`standards/rules.md`' notes/links.md
  [ -z "$(git status --porcelain)" ]
  run chorus migrate --to 2.1
  [[ "$output" == *"every document has its front matter"* ]]
}

@test "ui links: CHORUS_UI_URL set, new item, new doc and --attach print the record's page; show --url; --json url; unset, none" {
  mkdir -p "$HOME/.config/chorus" && ln -s "$PKG/home/.config/chorus/chorus.env" "$HOME/.config/chorus/chorus.env"
  run chorus show acme-k3q7 --url
  [ "$status" -eq 69 ] && [[ "$output" == *"CHORUS_UI_URL is empty"* ]]
  run chorus show acme-k3q7 --json
  [ "$(jf "$output" .url)" = null ]
  run chorus new item --kind task "No link"
  [ "${#lines[@]}" -eq 2 ] && [[ "${lines[1]}" == next:* ]]
  run chorus config set CHORUS_UI_URL=https://ui.example.ts.net/
  [ "$status" -eq 0 ]
  # a store is a wsm repository (its space's role: docs): ?repo=<its id>
  [ "$(chorus store list --json | jq -r '.[0].source_id')" = acme/docs ]
  local q="?repo=acme/docs"
  run chorus show acme-k3q7 --url
  [ "$status" -eq 0 ] && [ "$output" = "https://ui.example.ts.net/items/acme-k3q7$q" ]
  run chorus show alpha --url
  [ "$output" = "https://ui.example.ts.net/units/alpha$q" ]
  run chorus show notes/idea.md --url
  [ "$output" = "https://ui.example.ts.net/docs/notes/idea.md$q" ]
  run chorus show items/acme-k3q7-build-the-one.research.md --url
  [ "$output" = "https://ui.example.ts.net/docs/items/acme-k3q7-build-the-one.research.md$q" ]
  run chorus show acme-k3q7 --json
  [ "$(jf "$output" .url)" = "https://ui.example.ts.net/items/acme-k3q7$q" ]
  run chorus show acme-k3q7
  [[ "$output" == *"URL: https://ui.example.ts.net/items/acme-k3q7$q"* ]]
  run chorus list --json
  [ "$(jf "$output" '.[] | select(.id == "acme-x9z2") | .url')" = "https://ui.example.ts.net/items/acme-x9z2$q" ]
  run chorus docs --json
  [ "$(jf "$output" '.[] | select(.path == "standards/files.md") | .url')" = "https://ui.example.ts.net/docs/standards/files.md$q" ]
  run chorus units list --json
  [ "$(jf "$output" '.[] | select(.unit == "beta") | .url')" = "https://ui.example.ts.net/units/beta$q" ]
  # new item, new doc, --attach: the path, then the link; --json: url
  run chorus new item --kind task "Linked"
  [ "$status" -eq 0 ]
  new=$(basename "${lines[0]}" .md); new="${new%-linked}"
  [ "${lines[1]}" = "https://ui.example.ts.net/items/$new$q" ]
  run chorus new item --kind task "Linked too" --json
  [ "$(jf "$output" .result.url)" = "https://ui.example.ts.net/items/$(jf "$output" .result.id)$q" ]
  run chorus new doc --type note "A linked note"
  [ "${lines[0]}" = "~/docs/notes/a-linked-note.md" ] && [ "${lines[1]}" = "https://ui.example.ts.net/docs/notes/a-linked-note.md$q" ]
  run chorus new doc --type guide "A guide" --json
  [ "$(jf "$output" .result.url)" = "https://ui.example.ts.net/docs/guides/a-guide.md$q" ]
  run chorus new item --attach review acme-x9z2 "Holds up."
  [ "${lines[1]}" = "https://ui.example.ts.net/docs/items/acme-x9z2-two.review.md$q" ]
  # the environment wins; empty: no link
  CHORUS_UI_URL= run chorus new doc --type note "Quiet"
  [ "${#lines[@]}" -eq 2 ] && [[ "${lines[1]}" == next:* ]]
}

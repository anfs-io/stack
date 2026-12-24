#!/usr/bin/env bats
bats_require_minimum_version 1.5.0
# pim, run as a person runs it, in a temp HOME with every XDG directory inside it: the catalog's
# blueprints and targets (this source's blueprints/, the fixtures' lgat and lab organisations),
# the deployments in the spaces' repositories (a fake wsm), validate blueprint, plan (OpenTofu for
# real: init and validate reach the OpenTofu registry) and apply (the lab's blueprints, on
# OpenTofu's built-in provider: no account, no network). Credentials: a fake resolver's made-up
# values for test:// references; never a real secret, never a password manager.
#
# anfs's libraries: ANFS_TEST_LIB's (a core checkout's distro/lib/anfs), else ANFS_LIB's, else the
# installed anfs's; it needs blueprints/ and targets/ as kinds (anfs_kind_marker): the kinds
# register's (lib/anfs/kinds.sh), declared here as the installed package's are (its cache).
#   ANFS_TEST_LIB=~/work/pim-kernel/distro/lib/anfs timeout 900 bats tests/pim.bats </dev/null

unset ANFS_WORK ANFS_WORK_SAID  # a person's ANFS_WORK never reaches a test (lib/anfs/work.sh)

setup_file() {
  # OpenTofu, found once before HOME moves (mise's installs are the person's): its binary
  local t=""
  if command -v mise >/dev/null 2>&1; then
    t=$(mise x opentofu@1.13.9 -- sh -c 'command -v tofu' 2>/dev/null </dev/null) || t=""
  fi
  [[ -n "$t" ]] || t=$(command -v tofu 2>/dev/null) || t=""
  export TEST_PIM_TOFU="$t"
  # the providers, fetched once for the file
  export TF_PLUGIN_CACHE_DIR="$BATS_FILE_TMPDIR/plugins"
  mkdir -p "$TF_PLUGIN_CACHE_DIR"
}

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SRC="$(cd "$PKG/../.." && pwd)"
  FX="$BATS_TEST_DIRNAME/fixtures"
  TOOL="$PKG/home/.local/bin/pim"
  local lib="${ANFS_TEST_LIB:-${ANFS_LIB:-}}" a
  if [[ -z "$lib" ]] && a=$(command -v anfs); then
    a=$(cd -P "${a%/*}" && pwd -P)/${a##*/}
    while [[ ! -d "${a%/*/*}/lib/anfs" && -L "$a" ]]; do
      a=$(cd -P "${a%/*}" && cd -P "$(dirname "$(readlink "$a")")" && pwd -P)/$(basename "$(readlink "$a")")
    done
    lib="${a%/*/*}/lib/anfs"
  fi
  [[ -f "$lib/bash.sh" && -f "$lib/table.sh" ]] || skip "anfs's libraries are not at ${lib:-(no anfs)}"
  grep -q '^anfs_kind_marker()' "$lib/resolve.sh" || skip "anfs's libraries at $lib have no blueprints/ kind (anfs 0.51.0)"
  lib=$(cd -P "$lib" && pwd -P)
  T=$(cd -P "$BATS_TEST_TMPDIR" && pwd -P)
  mkdir -p "$T/home/.config/pim" "$T/bin"
  ln -s "$PKG/home/.config/pim/pim.env" "$T/home/.config/pim/pim.env"
  # nothing of the caller's: its settings, its directories, its colour, an agent harness's
  unset $(for _p in ${ANFS_TEST_UNSET:-}; do compgen -v "$_p"; done) $(compgen -v PCM_) "${!PIM_@}" "${!ANFS_@}" NO_COLOR CLICOLOR CLICOLOR_FORCE FORCE_COLOR TF_CLI_ARGS TF_DATA_DIR
  export HOME="$T/home"
  export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  export XDG_RUNTIME_DIR="$T/run"
  export ANFS_LIB="$lib" ANFS_LOG=off ANFS_EVENT_LOG=off COLUMNS=80
  mkdir -p "$XDG_STATE_HOME/anfs/kinds"
  printf '%s\n' "blueprints resource blueprint pim blueprint.yml package=anfs/pim" \
    "targets resource target pim target.yml package=anfs/pim" > "$XDG_STATE_HOME/anfs/kinds/declared"
  export PIM_LIB_DIR="$PKG/home/.local/lib/pim"
  [[ -z "${TEST_PIM_TOFU:-}" ]] || export PIM_TOFU="$TEST_PIM_TOFU"
  # the organisations: lgat (the fixtures' targets), lab (the tests' blueprints and target, a
  # copy: a test changes it), anfs (this source, its blueprints)
  local s="$XDG_DATA_HOME/anfs/sources"
  mkdir -p "$s/lgat" "$s/lab" "$s/anfs" "$XDG_CONFIG_HOME/anfs"
  cp -R "$FX/lab" "$T/lab"
  ln -s "$FX/lgat" "$s/lgat/anfs"
  ln -s "$T/lab" "$s/lab/anfs"
  ln -s "$SRC" "$s/anfs/extensions"
  cat > "$XDG_CONFIG_HOME/anfs/machine.yml" <<EOF
organizations:
  lgat: {resolve: auto, sources: {anfs: {origin: $FX/lgat}}}
  lab: {resolve: auto, sources: {anfs: {origin: $T/lab}}}
  anfs: {resolve: auto, sources: {extensions: {origin: $SRC}}}
EOF
  # the spaces' repositories: lgat/next's (the worked example) and lab/test's
  cp -R "$FX/repo" "$T/repo"
  cp -R "$FX/lab-repo" "$T/lab-repo"
  export PIM_TEST_REPOS="lgat/next=$T/repo lab/test=$T/lab-repo"
  cp "$FX/fake-wsm" "$T/bin/wsm"
  export PATH="$T/bin:$PATH"
  STATE="$XDG_STATE_HOME/pim"
}

needs_tofu() { [[ -n "${PIM_TOFU:-}" ]] || skip "no OpenTofu (mise x opentofu@1.13.9)"; }

# The widest line of $output
widest() { local l w=0; while IFS= read -r l; do (( ${#l} <= w )) || w=${#l}; done <<< "$output"; echo "$w"; }

# A blueprint <name> in organisation bad's source, its blueprint.yml from stdin; bad is made on
# first use (its categories: web, dns)
bad() {
  local d="$T/bad/blueprints/$1"
  if [[ ! -d "$T/bad" ]]; then
    mkdir -p "$T/bad/blueprints" "$XDG_DATA_HOME/anfs/sources/bad"
    printf 'categories:\n  web: Sites\n  dns: Names\n' > "$T/bad/blueprints/categories.yml"
    ln -s "$T/bad" "$XDG_DATA_HOME/anfs/sources/bad/anfs"
    B="$T/bad" yq -i '.organizations.bad = {"resolve": "auto", "sources": {"anfs": {"origin": strenv(B)}}}' "$XDG_CONFIG_HOME/anfs/machine.yml"
  fi
  mkdir -p "$d"
  cat > "$d/blueprint.yml"
}
# An implementation <provider> of bad's blueprint <name>, its main.tf from stdin
impl() { mkdir -p "$T/bad/blueprints/$1/$2"; cat > "$T/bad/blueprints/$1/$2/main.tf"; }

# A contract with one required input, one optional and one output
contract() {
  bad "$1" <<'EOF'
description: "A test contract"
categories: [web]
inputs:
  hostname: {description: "The hostname", required: true}
  ttl: {description: "Seconds"}
outputs:
  url: {description: "Its URL"}
EOF
}
PROVIDERS='terraform {
  required_providers {
    cloudflare = { source = "cloudflare/cloudflare", version = "~> 5.0" }
  }
}'

# --- the command line ----------------------------------------------------------------------------

@test "help: bare, -h and --help differ, within their sizes and 80 columns" {
  run "$TOOL"
  [ "$status" -eq 0 ]
  local bare="$output"
  (( ${#lines[@]} <= 15 ))
  (( $(widest) <= 80 ))
  run "$TOOL" -h
  [ "$status" -eq 0 ]
  local short="$output"
  (( ${#lines[@]} <= 40 ))
  (( $(widest) <= 80 ))
  run "$TOOL" --help
  [ "$status" -eq 0 ]
  (( ${#lines[@]} <= 80 ))
  (( $(widest) <= 80 ))
  [ "$bare" != "$short" ] && [ "$short" != "$output" ]
  run "$TOOL" plan --help
  [ "$status" -eq 0 ]
  (( ${#lines[@]} <= 60 ))
  run "$TOOL" frobnicate
  [ "$status" -eq 64 ]
  [ "${lines[-1]}" = "next: pim -h" ]
}

@test "settings: PIM_RESOLVER is declared, empty by default" {
  run "$TOOL" config list
  [ "$status" -eq 0 ]
  [[ "$output" == *PIM_RESOLVER*default* ]]
}

# --- blueprints ------------------------------------------------------------------------------------

@test "blueprint list: each blueprint and its implementations; filtered by provider and category" {
  run "$TOOL" blueprint list
  [ "$status" -eq 0 ]
  [[ "$output" == *$'anfs/dns-record\tcloudflare\tdns\t'* ]]
  [[ "$output" == *$'anfs/dns-zone\tcloudflare\tdns\t'* ]]
  [[ "$output" == *$'anfs/static-site\tcloudflare digitalocean\tweb\t'* ]]
  [[ "$output" == *$'lab/origin\tterraform\ttest\t'* ]]
  run "$TOOL" blueprint list --provider=digitalocean
  [ "$output" = $'anfs/static-site\tcloudflare digitalocean\tweb\tA static site: a directory of built files served at a hostname over HTTPS' ]
  run "$TOOL" blueprint list --category=dns --columns=blueprint
  [ "$output" = $'anfs/dns-record\nanfs/dns-zone' ]
  run "$TOOL" blueprint list --json
  [ "$(yq -p json -r '.[] | select(.blueprint == "anfs/static-site") | .provider | join(",")' <<< "$output")" = cloudflare,digitalocean ]
  [ "$(yq -p json -r '.[] | select(.blueprint == "anfs/static-site") | .source' <<< "$output")" = anfs/extensions ]
  ANFS_TABLE=aligned ANFS_TABLE_WIDTH=80 run "$TOOL" blueprint list
  [[ "${lines[0]}" == BLUEPRINT*PROVIDERS*CATEGORIES*DESCRIPTION ]]
  (( $(widest) <= 80 ))
}

@test "blueprint list: a higher organisation's blueprint of the same name shadows; its address names each" {
  contract static-site
  impl static-site cloudflare <<EOF
$PROVIDERS
variable "hostname" { type = string }
variable "ttl" { default = 1 }
output "url" { value = var.hostname }
EOF
  # anfs, the toolkit's own organisation, is the last: bad's static-site wins the bare name;
  # anfs's is shadowed, and still anfs/static-site
  run "$TOOL" blueprint list --json
  [ "$(yq -p json -r '.[] | select(.blueprint == "bad/static-site") | .shadowed' <<< "$output")" = false ]
  [ "$(yq -p json -r '.[] | select(.blueprint == "anfs/static-site") | .shadowed' <<< "$output")" = true ]
  run "$TOOL" blueprint show static-site --json
  [ "$(yq -p json -r '.blueprint' <<< "$output")" = bad/static-site ]
  run "$TOOL" blueprint show anfs/static-site --json
  [ "$(yq -p json -r '.description' <<< "$output")" = "A static site: a directory of built files served at a hostname over HTTPS" ]
}

@test "blueprint show: the contract (inputs, outputs) and the implementations" {
  run "$TOOL" blueprint show anfs/static-site --json
  [ "$status" -eq 0 ]
  [ "$(yq -p json -r '.provider | join(",")' <<< "$output")" = cloudflare,digitalocean ]
  [ "$(yq -p json -r '[.input[] | .name + ":" + (.required | tostring) + ":" + (.path | tostring)] | join(" ")' <<< "$output")" = "hostname:true:false assets:true:true" ]
  [ "$(yq -p json -r '[.output[].name] | join(" ")' <<< "$output")" = "url origin" ]
  run "$TOOL" blueprint show anfs/nothing
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "pim: blueprint 'anfs/nothing' not found" ]
}

@test "validate blueprint: the shipped blueprints pass (warnings for extras with no default), in the group's rows" {
  needs_tofu
  run "$TOOL" validate blueprint anfs/dns-zone anfs/dns-record anfs/static-site
  [ "$status" -eq 0 ]
  [[ "$output" != *$'\tfail\t'* ]]
  [[ "$output" == *$'anfs/static-site\tcontract\tok\tcontract: 2 inputs, 2 outputs; categories on the list'* ]]
  [[ "$output" == *$'anfs/static-site/cloudflare\textras\twarn\tproviders cloudflare; extras with no default: account_id'* ]]
  [[ "$output" == *$'anfs/static-site/digitalocean\textras\twarn\tproviders digitalocean; extras with no default: repository'* ]]
  [[ "$output" == *$'anfs/dns-record/cloudflare\timplementation\tok\tproviders cloudflare; every input and output, 1 extras'* ]]
  # the group's: --strict makes a warn fail; every blueprint (the default subject), --json's fields
  run "$TOOL" validate blueprint --strict anfs/static-site
  [ "$status" -eq 1 ]
  run "$TOOL" validate --json
  [ "$status" -eq 0 ]
  [ "$(yq -p json -r '[.[] | select(.status == "fail")] | length' <<< "$output")" = 0 ]
  [[ "$(yq -p json -r '.[] | select(.thing == "anfs/static-site/cloudflare") | .file' <<< "$output")" == */blueprints/static-site/cloudflare ]]
  # a checkout's blueprint, by its directory
  run "$TOOL" validate blueprint "$SRC/blueprints/dns-zone"
  [ "$status" -eq 0 ]
  [[ "$output" == *"$SRC/blueprints/dns-zone"$'\tcontract\tok\t'* ]]
  # the old command is gone
  run "$TOOL" blueprint check
  [ "$status" -eq 64 ]
}

@test "validate blueprint is static: no OpenTofu here is a skip row (never fetched), the contract still read" {
  printf '#!/bin/sh\nexit 1\n' > "$T/bin/mise"
  chmod +x "$T/bin/mise"
  PIM_TOFU= run "$TOOL" validate blueprint anfs/static-site --json
  [ "$status" -eq 0 ]
  [ "$(yq -p json -r '.[] | select(.thing == "anfs/static-site") | .status' <<< "$output")" = ok ]
  [ "$(yq -p json -r '.[] | select(.thing == "anfs/static-site/cloudflare") | .rule + " " + .status + " " + .fix' <<< "$output")" = "hcl skip mise install opentofu@1.13.9" ]
}

@test "validate blueprint fails: a missing input, an optional one without a default, a missing output, a sensitive one not sensitive" {
  needs_tofu
  contract site
  impl site cloudflare <<EOF
$PROVIDERS
variable "ttl" { type = number }
output "other" { value = 1 }
EOF
  run "$TOOL" validate blueprint bad/site
  [ "$status" -eq 1 ]
  [[ "$output" == *$'bad/site\tcontract\tok\t'* ]]
  [[ "$output" == *$'bad/site/cloudflare\tinput\tfail\t'"no variable for input 'hostname'"* ]]
  [[ "$output" == *"input 'ttl' is optional in the contract: its variable needs a default"* ]]
  [[ "$output" == *"no output 'url'"* ]]
  bad secret <<'EOF'
description: "A secret"
inputs:
  token: {required: true, sensitive: true}
outputs:
  id: {}
EOF
  impl secret cloudflare <<EOF
$PROVIDERS
variable "token" { type = string }
output "id" { value = 1 }
EOF
  run "$TOOL" validate blueprint bad/secret
  [ "$status" -eq 1 ]
  [[ "$output" == *"input 'token' is sensitive in the contract: its variable needs sensitive = true"* ]]
}

@test "validate blueprint fails: an unknown category (did you mean), no implementation, no providers, HCL that does not parse" {
  needs_tofu
  bad typo <<'EOF'
description: "A typo"
categories: [wbe, nothing]
outputs:
  id: {}
EOF
  run "$TOOL" validate blueprint bad/typo
  [ "$status" -eq 1 ]
  [[ "$output" == *"category 'wbe' is not on the list (did you mean web?)"* ]]
  [[ "$output" == *"category 'nothing' is not on the list"* ]]
  [[ "$output" == *"no implementation: a folder per provider beside blueprint.yml"* ]]
  bad bare <<'EOF'
description: "No providers"
outputs:
  id: {}
EOF
  impl bare plain <<'EOF'
output "id" { value = 1 }
EOF
  impl bare broken <<'EOF'
variable "x" {
EOF
  run "$TOOL" validate blueprint bad/bare
  [ "$status" -eq 1 ]
  [[ "$output" == *$'bad/bare/plain\tproviders\tfail\tno required_providers: an implementation names its providers'* ]]
  [[ "$output" == *$'bad/bare/broken\thcl\tfail\tError: Unclosed configuration block'* ]]
  bad keys <<'EOF'
description: "A key pim does not read"
provides: static-site
outputs:
  id: {}
EOF
  run "$TOOL" validate blueprint bad/keys
  [ "$status" -eq 1 ]
  [[ "$output" == *"blueprint.yml: not a key pim reads: provides"* ]]
}

# --- targets and deployments ---------------------------------------------------------------------

@test "target list and show: provider, account, the credentials' names; never a reference's value" {
  run "$TOOL" target list
  [ "$status" -eq 0 ]
  [[ "$output" == *$'lgat/cloudflare\tcloudflare\t0123456789abcdef0123456789abcdef\t'* ]]
  [[ "$output" == *$'lgat/digitalocean\tdigitalocean\tlgat\t'* ]]
  run "$TOOL" target show lgat/digitalocean
  [ "$status" -eq 0 ]
  [[ "$output" == *"DIGITALOCEAN_TOKEN"* ]]
  [[ "$output" != *"test://"* ]]
  run "$TOOL" target show lgat/cloudflare --json
  [ "$(yq -p json -r '.input[0].name + "=" + .input[0].value' <<< "$output")" = account_id=0123456789abcdef0123456789abcdef ]
  [ "$(yq -p json -r '.credential | join(",")' <<< "$output")" = CLOUDFLARE_API_TOKEN ]
}

@test "deployment list and show: found through the spaces' repositories, addressed <space>/<name>" {
  run "$TOOL" deployment list
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = $'lab/test/origin\t-\tlab/origin\tlab/here' ]
  [ "${lines[2]}" = $'lgat/next/site\t-\tanfs/static-site\tlgat/digitalocean' ]
  [ "${lines[3]}" = $'lgat/next/www\t-\tanfs/dns-record\tlgat/cloudflare' ]
  run "$TOOL" deployment show www --json
  [ "$status" -eq 0 ]
  [ "$(yq -p json -r '.reference[0].name + " " + .reference[0].from' <<< "$output")" = "content lgat/next/site.origin" ]
  [ "$(yq -p json -r '.state' <<< "$output")" = "$STATE/lgat/next/www" ]
  # a name in two spaces: the address names one
  cp "$T/repo/deployments/www.yml" "$T/lab-repo/deployments/www.yml"
  run "$TOOL" deployment show www
  [ "$status" -eq 1 ]
  [[ "$output" == *"deployment 'www' is more than one: lab/test/www, lgat/next/www"* ]]
}

# --- plan ------------------------------------------------------------------------------------------

@test "plan, no credentials: the worked example's root modules and tfvars, site before www, validated, stopped before planning" {
  needs_tofu
  run --separate-stderr "$TOOL" plan lgat/next/www lgat/next/site
  [ "$status" -eq 75 ]
  # dependency order: site (www refers to site.origin) first
  [[ "${lines[0]}" == "  lgat/next/site  validated  digitalocean: root module and tfvars written, tofu init and validate passed; stopped before planning: DIGITALOCEAN_TOKEN did not resolve"* ]]
  [[ "${lines[1]}" == "  lgat/next/www   waiting    cloudflare: root module and tfvars written, tofu init and validate passed; waiting for lgat/next/site.origin (apply it, then pim plan lgat/next/www)" ]]
  [[ "$stderr" == *"stopped before planning 1: their targets' credentials did not resolve"* ]]
  [[ "$stderr" == *"1 waiting: a deployment they refer to has no outputs yet"* ]]
  local site="$STATE/lgat/next/site" www="$STATE/lgat/next/www"
  # the root module: the provider from the target, the module by its local path, the outputs
  grep -q '^provider "digitalocean" {$' "$site/main.tf"
  grep -q '^module "static-site" {$' "$site/main.tf"
  grep -qx '  source = "../../../../../share/anfs/sources/anfs/extensions/blueprints/static-site/digitalocean"' "$site/main.tf"
  grep -qx '  hostname = var.hostname' "$site/main.tf"
  grep -q '^output "origin" {$' "$site/main.tf"
  grep -qx '      source  = "digitalocean/digitalocean"' "$site/main.tf"
  # the tfvars: the deployment's inputs, assets made absolute
  [ "$(yq -p json -r '.hostname' "$site/terraform.tfvars.json")" = www.lgat.io ]
  [ "$(yq -p json -r '.assets' "$site/terraform.tfvars.json")" = "$T/repo/site/dist" ]
  # www: the target's account_id is not one of dns-record's variables, so not passed; site.origin
  # has no value yet: no placeholder, the input left out, the deployment waiting on it
  [ "$(yq -p json -r 'has("content")' "$www/terraform.tfvars.json")" = false ]
  grep -qx '  content = var.content' "$www/main.tf"
  [ "$(yq -p json -r 'has("account_id")' "$www/terraform.tfvars.json")" = false ]
  [ "$(yq -p json -r '.proxied' "$www/terraform.tfvars.json")" = true ]
  grep -q '^provider "cloudflare" {$' "$www/main.tf"
  [ "$(yq -r '.status + " " + (.waiting_for | join(","))' "$www/record.yml")" = "waiting lgat/next/site.origin" ]
  [ "$(yq -r '.blueprint + " " + .implementation + " " + .target' "$site/record.yml")" = "anfs/static-site digitalocean lgat/digitalocean" ]
  [ -n "$(yq -r '.commit' "$site/record.yml")" ]
  [ ! -e "$site/plan.tfplan" ]
  run "$TOOL" deployment list --status=validated,waiting --columns=deployment,status
  [ "$output" = $'lgat/next/site\tvalidated\nlgat/next/www\twaiting' ]
  # the folder rule and its mode
  [ "$(stat -f %Lp "$site" 2>/dev/null || stat -c %a "$site")" = 700 ]
}

@test "plan, credentials resolved (the fake resolver): saved plans; no value of theirs in any file" {
  needs_tofu
  export PIM_RESOLVER="$FX/fake-resolver"
  run "$TOOL" plan lgat/next/site lgat/next/www
  [ "$status" -eq 75 ]
  [[ "${lines[0]}" == "  lgat/next/site  planned    digitalocean: saved plan" ]]
  [[ "${lines[1]}" == "  lgat/next/www   waiting    cloudflare: "*"waiting for lgat/next/site.origin"* ]]
  [ -f "$STATE/lgat/next/site/plan.tfplan" ]
  run grep -rl -e 'fake-testlgat' "$STATE" "$T/repo"
  [ "$status" -eq 1 ]
  # www waits: there is no plan to apply
  run "$TOOL" apply -y lgat/next/www
  [ "$status" -eq 1 ]
  [[ "$output" == *"lgat/next/www"*refused*"no saved plan (waiting): pim plan lgat/next/www"* ]]
}

@test "plan: the implementation the target picks, implementation: over it, and what is refused" {
  needs_tofu
  # a target whose provider no implementation has
  mkdir -p "$T/lab/targets/aws"
  printf 'provider: aws\n' > "$T/lab/targets/aws/target.yml"
  printf 'blueprint: anfs/static-site\ntarget: lab/aws\ninputs: {hostname: x, assets: .}\n' > "$T/lab-repo/deployments/nowhere.yml"
  run "$TOOL" plan nowhere
  [ "$status" -eq 1 ]
  [[ "$output" == *"anfs/static-site has no implementation for aws (it has: cloudflare, digitalocean)"* ]]
  # an input that is no variable of the implementation
  printf 'blueprint: lab/pointer\ntarget: lab/here\ninputs: {to: x, from: y}\n' > "$T/lab-repo/deployments/extra.yml"
  run "$TOOL" plan extra
  [ "$status" -eq 1 ]
  [[ "$output" == *"input 'from' is not a variable of lab/pointer's terraform implementation"* ]]
  # a required variable with no value
  printf 'blueprint: lab/pointer\ntarget: lab/here\n' > "$T/lab-repo/deployments/empty.yml"
  run "$TOOL" plan empty
  [ "$status" -eq 1 ]
  [[ "$output" == *"input 'to' has no value"* ]]
  # implementation: names a folder the provider would not
  printf 'blueprint: lab/pointer\ntarget: lab/here\nimplementation: elsewhere\ninputs: {to: x}\n' > "$T/lab-repo/deployments/named.yml"
  run "$TOOL" plan named
  [ "$status" -eq 1 ]
  [[ "$output" == *"lab/pointer has no implementation for elsewhere (it has: terraform)"* ]]
  # a cycle of references
  printf 'blueprint: lab/pointer\ntarget: lab/here\ninputs: {to: b.points_to}\n' > "$T/lab-repo/deployments/a.yml"
  printf 'blueprint: lab/pointer\ntarget: lab/here\ninputs: {to: a.points_to}\n' > "$T/lab-repo/deployments/b.yml"
  run "$TOOL" plan a
  [ "$status" -eq 1 ]
  [[ "$output" == *"a cycle of references through lab/test/a"* ]]
}

# --- apply -----------------------------------------------------------------------------------------

@test "apply: the saved plan, in order; a reference's outputs reach the next plan; a sensitive input never in a file" {
  needs_tofu
  export PIM_RESOLVER="$FX/fake-resolver"
  run "$TOOL" plan lab/test/origin lab/test/pointer
  [ "$status" -eq 75 ]
  [[ "$output" == *"lab/test/pointer  waiting"* ]]
  # the sensitive input: TF_VAR_secret for the tofu process, never in the tfvars
  [ "$(yq -p json -r 'has("secret")' "$STATE/lab/test/origin/terraform.tfvars.json")" = false ]
  grep -A1 '^variable "secret" {$' "$STATE/lab/test/origin/main.tf" | grep -q 'sensitive = true'
  # no terminal and no -y: refused
  run "$TOOL" apply lab/test/origin
  [ "$status" -eq 64 ]
  run "$TOOL" apply -y lab/test/origin lab/test/pointer
  [ "$status" -eq 1 ]
  [[ "${lines[0]}" == "  lab/test/origin   applied    terraform; outputs: host" ]]
  [[ "${lines[1]}" == "  lab/test/pointer  refused    no saved plan (waiting): pim plan lab/test/pointer" ]]
  [ "$(yq -p json -r '.host.value' "$STATE/lab/test/origin/outputs.json")" = alpha.example.test ]
  [ ! -e "$STATE/lab/test/origin/plan.tfplan" ]
  # planned again: the output is the input
  run "$TOOL" plan lab/test/pointer
  [ "$status" -eq 0 ]
  [ "$(yq -p json -r '.to' "$STATE/lab/test/pointer/terraform.tfvars.json")" = alpha.example.test ]
  run "$TOOL" apply -y
  [ "$status" -eq 0 ]
  [[ "$output" == *"lab/test/pointer  applied    terraform; outputs: points_to"* ]]
  [ "$(yq -p json -r '.points_to.value' "$STATE/lab/test/pointer/outputs.json")" = alpha.example.test ]
  run "$TOOL" deployment list --columns=deployment,status --status=applied
  [ "$output" = $'lab/test/origin\tapplied\nlab/test/pointer\tapplied' ]
  run grep -rl -e 'fake-testlab' "$STATE" "$T/lab-repo"
  # the state and the saved plan hold a sensitive input's value (state encryption, anfs-2ee4):
  # nothing else does
  [[ -z "$(printf '%s\n' "$output" | grep -v -e '/terraform.tfstate' || true)" ]]
}

@test "apply refuses a plan whose blueprint moved since, or whose reference was applied again" {
  needs_tofu
  export PIM_RESOLVER="$FX/fake-resolver"
  "$TOOL" plan lab/test/origin >/dev/null
  echo '# a change' >> "$T/lab/blueprints/origin/terraform/main.tf"
  run "$TOOL" apply -y lab/test/origin
  [ "$status" -eq 1 ]
  [[ "$output" == *"lab/origin moved since the plan"*"pim plan lab/test/origin"* ]]
  "$TOOL" plan lab/test/origin >/dev/null
  "$TOOL" apply -y lab/test/origin >/dev/null
  "$TOOL" plan lab/test/pointer >/dev/null
  # origin applied again with another output: pointer's plan is stale
  yq -i '.inputs.name = "beta"' "$T/lab-repo/deployments/origin.yml"
  "$TOOL" plan lab/test/origin >/dev/null
  "$TOOL" apply -y lab/test/origin >/dev/null
  run "$TOOL" apply -y lab/test/pointer
  [ "$status" -eq 1 ]
  [[ "$output" == *"lab/test/origin was applied again since the plan: pim plan lab/test/pointer"* ]]
}

@test "apply: no saved plan is refused; a held run lock is 75" {
  run "$TOOL" apply -y lab/test/origin
  [ "$status" -eq 1 ]
  [[ "$output" == *"no saved plan (never planned): pim plan lab/test/origin"* ]]
  mkdir -p "$STATE/run.lock"
  sleep 600 </dev/null >/dev/null 2>&1 &
  local pid=$!
  echo "$pid" > "$STATE/run.lock/pid"
  run timeout 60 "$TOOL" plan lab/test/origin
  kill "$pid" 2>/dev/null || true
  [ "$status" -eq 75 ]
  [[ "$output" == *"another pim run holds the lock"* ]]
}

@test "apply -n: the plan (each saved plan applied, or refused and why), nothing changed, no tofu run; without -y the plan before the question" {
  needs_tofu
  export PIM_RESOLVER="$FX/fake-resolver"
  run "$TOOL" plan lab/test/origin lab/test/pointer
  [ "$status" -eq 75 ]
  # tofu recorded from here: -n runs none
  local calls="$T/tofu.calls" real="$PIM_TOFU" before
  printf '#!/usr/bin/env bash\necho "tofu $*" >> %q\nexec %q "$@"\n' "$calls" "$real" > "$T/tofu"
  chmod +x "$T/tofu"
  export PIM_TOFU="$T/tofu"
  : > "$calls"
  before=$(cd "$T" && find . -path ./tofu.calls -prune -o -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum)
  run "$TOOL" apply -n lab/test/origin lab/test/pointer
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "Plan for pim apply lab/test/origin lab/test/pointer; nothing is changed (-n):" ]
  [[ "${lines[1]}" == "  apply    lab/test/origin: its saved plan (terraform on lab/here, tofu apply plan.tfplan), then its outputs recorded"* ]]
  [ "${lines[2]}" = "  refuse   lab/test/pointer: no saved plan (waiting): pim plan lab/test/pointer" ]
  [ "${lines[3]}" = "Nothing is changed (-n)" ]
  [ ! -s "$calls" ]
  [ "$(cd "$T" && find . -path ./tofu.calls -prune -o -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum)" = "$before" ]
  # every deployment with a plan
  run "$TOOL" apply --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"Plan for pim apply lab/test/origin; nothing is changed (-n):"* ]]
  # no -y, no terminal: the plan, then the refusal (64)
  run "$TOOL" apply lab/test/origin
  [ "$status" -eq 64 ]
  [[ "$output" == "pim apply lab/test/origin will:"*"apply    lab/test/origin"* ]]
  [ ! -s "$calls" ]
  [ "$(cd "$T" && find . -path ./tofu.calls -prune -o -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum)" = "$before" ]
}

# --- the implementations ---------------------------------------------------------------------------

@test "every implementation: tofu init and tofu validate pass (the OpenTofu registry)" {
  needs_tofu
  local d n=0
  for d in "$SRC"/blueprints/*/*/; do
    compgen -G "$d*.tf" >/dev/null || continue
    rm -rf "$T/v" && mkdir -p "$T/v" && cp "$d"*.tf "$T/v/"
    run "$PIM_TOFU" -chdir="$T/v" init -backend=false -input=false -no-color
    [ "$status" -eq 0 ] || { echo "$d: $output"; return 1; }
    run "$PIM_TOFU" -chdir="$T/v" validate -no-color
    [ "$status" -eq 0 ] || { echo "$d: $output"; return 1; }
    n=$((n + 1))
  done
  [ "$n" -eq 4 ]
}

@test "completion: <org>/<name> from sources/<org>/<source>/blueprints and targets, and the name; never the source's label" {
  printf '  c: {resolve: auto, sources: {extra: {origin: "/nowhere"}}}\n' >> "$XDG_CONFIG_HOME/anfs/machine.yml"
  local s="$XDG_DATA_HOME/anfs/sources/c/extra"
  mkdir -p "$s/blueprints/cdbp" "$s/targets/cdtg"
  printf 'description: test\n' > "$s/blueprints/cdbp/blueprint.yml"
  printf 'description: test\n' > "$s/targets/cdtg/target.yml"
  run "$TOOL" __complete blueprint show ''
  [ "$status" -eq 0 ]
  [[ $'\n'"$output"$'\n' == *$'\n'cdbp$'\n'c/cdbp$'\n'* ]]
  [[ "$output" != *extra* ]]
  run "$TOOL" __complete target show ''
  [[ $'\n'"$output"$'\n' == *$'\n'cdtg$'\n'c/cdtg$'\n'* ]]
}

@test "blueprint path and target path: the directories; cd through the shell function" {
  run "$TOOL" blueprint path anfs/dns-zone
  [ "$status" -eq 0 ]
  [ "$(cd -P "$output" && pwd -P)" = "$(cd -P "$SRC/blueprints/dns-zone" && pwd -P)" ]
  run "$TOOL" target path lgat/cloudflare
  [ "$status" -eq 0 ]
  [ -f "$output/target.yml" ]
  run "$TOOL" blueprint path anfs/nothing
  [ "$status" -eq 1 ]
  # the shell function: _anfs_cd (anfs/core's sh/10-lib/anfs.sh) asks pim <group> path
  local sh="$ANFS_LIB/../../../packages/core/home/.config/sh/10-lib/anfs.sh"
  [[ -f "$sh" ]] || sh="$(dirname "$ANFS_LIB")/../../packages/core/home/.config/sh/10-lib/anfs.sh"
  [[ -f "$sh" ]] || skip "anfs/core's shell library is not beside $ANFS_LIB"
  run bash -c "anfs_complete() { :; }; PATH='$PKG/home/.local/bin':\$PATH; . '$sh'; . '$PKG/home/.config/sh/20-tools/pim.sh'; pim blueprint cd anfs/dns-zone && pwd -P; pim target cd lgat/cloudflare && test -f target.yml && echo target-ok"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$(cd -P "$SRC/blueprints/dns-zone" && pwd -P)" ]
  [ "${lines[1]}" = target-ok ]
}

# cim: a network or service entry's run directory, and OpenTofu. Each entry gets a directory of
# its own, $SITE_STATE/tofu/<layer>/<entry>/, made again before every run from what it is made
# of:
#
#   main.tf                  the root module: the provider, the backend type, the kind's module
#   site.auto.tfvars.json    the site's facts (cim_site_json); a network entry's with where
#                            its VMs' agents send (telemetry: the receiver's address and
#                            VictoriaLogs' port, as a Debian host's fingerprint has them); the
#                            services, which hold the receiver, do not
#   entry.auto.tfvars.json   the entry, with its name
#   proxmox.auto.tfvars.json the cluster's API endpoint (site.yml's proxmox:)
#   backend.hcl              the backend's settings (site.yml's tofu.backend; never a secret)
#   tfplan, tfplan.fp        the plan an apply made, and the fingerprint it was made from
#   lan_hosts.yml            what it put on the LAN, at its last apply (entries.sh)
#   terraform.tfstate        a local backend's state (backend.hcl's path, wherever tofu runs)
#
# So it can be run by hand: tofu -chdir=<that directory> plan (cim network show <entry> prints
# it). Its runs' logs are the site's run logs (logs/runs/). A plan changes nothing in the state:
# it makes the same directory in the site's cache ($SITE_CACHE/tofu/<layer>/<entry>/, the same
# backend.hcl, so the same state), its logs there too, runs tofu plan -lock=false (cim's lock
# keeps cim's runs out) and keeps tfplan and tfplan.fp there: apply applies that plan, in that
# directory, while its fingerprint is the entry's still. Reads (list, show, status) write
# nothing: the fingerprint alone (cim_tofu_render - ). Sourced by cim.sh; functions only.

# The pins: OpenTofu, run through mise, and the provider every root module asks for
# shellcheck disable=SC2034 # its globals are the library's and the commands' (cim.sh)
CIM_PIN_TOFU=1.13.9
CIM_PIN_PROXMOX=0.123.1
# How long a rebuilt member has to answer on ssh before the next one is touched (seconds)
: "${CIM_WAIT:=300}"

# The OpenTofu cim runs, as words into TOFU (an array)
cim_tofu_cmd() {
  anfs_require mise "https://mise.jdx.dev, which core installs"
  TOFU=(mise x "opentofu@$CIM_PIN_TOFU" -- tofu)
}

# The backend's type: site.yml's tofu.backend, a type (local, s3, pg, http) or {type, config};
# a state per entry whichever it is (cim.md §8). Sets BACKEND. Default: local, in the entry's
# run directory in the state.
cim_tofu_backend_type() {
  BACKEND="$(cim_conf '.tofu.backend | select(tag == "!!str")')"
  [[ -n "$BACKEND" ]] || BACKEND="$(cim_conf '.tofu.backend.type')"
  [[ -n "$BACKEND" ]] || BACKEND=local
  case "$BACKEND" in
    local|s3|pg|http) ;;
    *) anfs_die "$(anfs_display "$SITE_CONF"): tofu.backend $BACKEND is not one cim sets up (local, s3, pg, http)" ;;
  esac
}

# The backend's settings, backend.hcl, printed: site.yml's tofu.backend's config with {site},
# {layer} and {entry} filled in; a local state's path is <state dir>/terraform.tfstate, the
# entry's run directory in the site's state, wherever tofu runs (cim_tofu_backend_type first).
# Usage: cim_tofu_backend_hcl <layer> <name> <state dir>
cim_tofu_backend_hcl() {
  local layer="$1" name="$2" wd="$3" k v
  echo "# Made by cim from $(anfs_display "$SITE_CONF") (tofu.backend): remade on every run"
  case "$BACKEND" in
    local) printf 'path = "%s"\n' "$wd/terraform.tfstate" ;;
    s3)    yq -e '.tofu.backend.config.key' "$SITE_CONF" >/dev/null 2>&1 || printf 'key = "cim/%s/%s/%s.tfstate"\n' "$SITE_NAME" "$layer" "$name" ;;
    pg)    yq -e '.tofu.backend.config.schema_name' "$SITE_CONF" >/dev/null 2>&1 || printf 'schema_name = "cim_%s_%s_%s"\n' "${SITE_NAME//-/_}" "$layer" "${name//-/_}" ;;
  esac
  while IFS=$'\t' read -r k v; do
    [[ -n "$k" ]] || continue
    v="${v//\{site\}/$SITE_NAME}"; v="${v//\{layer\}/$layer}"; v="${v//\{entry\}/$name}"
    printf '%s = "%s"\n' "$k" "$v"
  done < <(yq -r '.tofu.backend | select(tag == "!!map") | .config // {} | to_entries | .[] | .key + "\t" + (.value | tostring)' "$SITE_CONF" 2>/dev/null)
}

# The root module, main.tf, printed, its kind's module at <rel> (the kind's directory, relative
# to where it is written). Usage: cim_tofu_main_tf <layer> <name> <rel> (KIND set)
cim_tofu_main_tf() {
  local layer="$1" name="$2" rel="$3"
  cat <<TF
# Made by cim for $SITE_NAME's $layer/$name, a $KIND: remade on every run, never edited.
# Its entry: $name in $(anfs_display "$(cim_layer_file "$layer")"); its kind: $(anfs_display "$(cim_kind_dir "$KIND")").

terraform {
  required_version = ">= 1.10"
  required_providers {
    proxmox = { source = "bpg/proxmox", version = "$CIM_PIN_PROXMOX" }
  }
  backend "$BACKEND" {}
}

variable "site" { type = any }
variable "entry" { type = any }
variable "proxmox" {
  type = object({ endpoint = string, insecure = bool, ssh_user = string, nodes = map(string) })
}

provider "proxmox" {
  # The cluster address (the node block's .x0, keepalived) unless site.yml says otherwise
  endpoint = coalesce(var.proxmox.endpoint, "https://\${cidrhost(var.site.lan.cidr, var.site.ip_blocks["node"][0])}:8006/")
  insecure = var.proxmox.insecure
  # The API token is PROXMOX_VE_API_TOKEN, which cim sets for the run: CIM_PROXMOX_API_TOKEN, else
  # the cluster layer's own (secrets/cluster/proxmox-api-token).
  # Uploads (the members' cloud-init) go over ssh, through the site's agent: the site key alone.
  # Each node's address from hosts.yml (target_ip): without it the provider asks the node's
  # network config, which names no address on a node whose bridge takes DHCP (found on node2)
  ssh {
    agent    = true
    username = var.proxmox.ssh_user
    dynamic "node" {
      for_each = var.proxmox.nodes
      content {
        name    = node.key
        address = node.value
      }
    }
  }
}

module "entry" {
  source = "$rel"
  site   = var.site
  entry  = var.entry
}

output "entry" {
  value = module.entry
}
TF
}

# The variables' files, each printed: site (the site's facts, a network entry's with where its
# VMs' agents send), entry (the entry, with its name), proxmox (the cluster's API endpoint).
# Usage: cim_tofu_vars <layer> <name> site|entry|proxmox
cim_tofu_vars() {
  local layer="$1" name="$2"
  case "$3" in
    site)
      if [[ "$layer" == network ]]; then
        cim_site_json | TELEMETRY="$(cim_telemetry_json)" yq -p=json -o=json -I=2 \
          '{"site": (. + {"telemetry": (strenv(TELEMETRY) | from_json | with_entries(select(.key == "address" or .key == "vl_http_port"))
            | select(.address != null and .address != "") // {})})}'
      else
        cim_site_json | yq -o=json -I=2 '{"site": .}'
      fi ;;
    entry)
      N="$name" yq -o=json -I=2 '{"entry": (.[strenv(N)] + {"name": strenv(N)})}' "$(cim_layer_file "$layer")" ;;
    proxmox)
      USER_="$(cim_yq '.automation_user' "$SITE_INV/group_vars/all.yml")" \
      NODES="$(yq -o=json -I=0 '(.all.hosts // {}) | with_entries(select(.value.target_ip != null and .value.target_ip != "")) | map_values(.target_ip)' "$SITE_INV/hosts.yml" 2>/dev/null || echo '{}')" \
        yq -o=json -I=2 '{"proxmox": {
          "nodes": (strenv(NODES) | from_json // {}),
          "endpoint": ((.proxmox.endpoint | select(. != "")) // null),
          "insecure": ((.proxmox.insecure | tostring) != "false"),
          "ssh_user": (.proxmox.ssh_user // (strenv(USER_) | select(. != "")) // "ansible")}}' "$SITE_CONF" ;;
  esac
}

# Make an entry's run directory (cim_entry_problem first): in <root>'s tofu/<layer>/<entry>/,
# root the site's state (the default), or its cache (a plan: cim_scratch), or - for none (a
# read: its fingerprint alone, nothing written). Sets WD (that directory; for -, the state's),
# STATE_WD (the state's, which holds what is kept: a local state, lan_hosts.yml), KIND, BACKEND
# and FP: the fingerprint of everything it is made from (the variables, the root module as the
# state's run directory has it, the backend, the kind's and the shared modules' files): the
# same wherever it is made. Usage: cim_tofu_render <layer> <name> [<root>|-]
cim_tofu_render() {
  local layer="$1" name="$2" root="${3:-$SITE_STATE}" v
  KIND="$(cim_entry_kind "$layer" "$name")"
  STATE_WD="$SITE_STATE/tofu/$layer/$name"
  cim_tofu_backend_type
  if [[ "$root" == - ]]; then
    WD="$STATE_WD"
  else
    WD="$root/tofu/$layer/$name"
    mkdir -p "$WD"
    cim_tofu_backend_hcl "$layer" "$name" "$STATE_WD" > "$WD/backend.hcl"
    cim_tofu_main_tf "$layer" "$name" "$(realpath -m --relative-to="$WD" "$(cim_kind_dir "$KIND")")" > "$WD/main.tf"
    for v in site entry proxmox; do cim_tofu_vars "$layer" "$name" "$v" > "$WD/$v.auto.tfvars.json"; done
  fi
  FP="$( { for v in entry proxmox site; do
             if [[ "$root" == - ]]; then cim_tofu_vars "$layer" "$name" "$v"; else cat "$WD/$v.auto.tfvars.json"; fi
           done
           cim_tofu_main_tf "$layer" "$name" "$(realpath -m --relative-to="$STATE_WD" "$(cim_kind_dir "$KIND")")"
           if [[ "$root" == - ]]; then cim_tofu_backend_hcl "$layer" "$name" "$STATE_WD"; else cat "$WD/backend.hcl"; fi
           find "$(cim_kind_dir "$KIND")" "$CIM_LIB_DIR/kinds/modules" -type f \( -name '*.tf' -o -name '*.tftpl' -o -name verify.sh \) \
             -not -path '*/.terraform/*' -not -path '*/tests/*' | sort | xargs cat
         } | sha256sum | cut -c1-16 )"
}

# Run OpenTofu in an entry's directory, its output to the terminal and a log. Prints the command
# first. Returns tofu's status; the log is LAST_LOG. CIM_QUIET=true: the output in the log
# alone. The API token tofu runs with (PROXMOX_VE_API_TOKEN, user@realm!name=secret) is masked in
# both, whole and its secret alone (core's anfs_run_masked: a provider's error may quote it).
# Usage: cim_tofu_run <layer> <name> <run> <args...>
cim_tofu_run() {
  local layer="$1" name="$2" run="$3" log rc
  local PROXMOX_VE_API_SECRET=""
  shift 3
  cim_tofu_cmd
  declare -F anfs_run_masked >/dev/null ||
    anfs_die_next "anfs source update anfs/kernel" "cim needs anfs/core 0.45.0 or newer (anfs_run_masked, to keep the API token out of tofu's output)"
  [[ "${PROXMOX_VE_API_TOKEN:-}" != *=* ]] || PROXMOX_VE_API_SECRET="${PROXMOX_VE_API_TOKEN#*=}"
  log="$(cim_log_new "$layer-$name-$run")"
  LAST_LOG="$log"
  echo "\$ ${TOFU[*]} -chdir=$(anfs_display "$WD") $*" >&2
  {
    echo "# cim $CIM_VERSION, $SITE_NAME's $layer/$name, $run, $(date -Is)"
    echo "# ${TOFU[*]} -chdir=$WD $*"
  } > "$log"
  set +e
  if ${CIM_QUIET:-false}; then
    TF_IN_AUTOMATION=1 TF_PLUGIN_CACHE_DIR="$CIM_PLUGINS" \
      anfs_run_masked PROXMOX_VE_API_TOKEN PROXMOX_VE_API_SECRET -- \
      "${TOFU[@]}" -chdir="$WD" "$@" 2>&1 | sed -E 's/\x1b\[[0-9;]*[A-Za-z]//g' >> "$log"
    rc=${PIPESTATUS[0]}
  else
    TF_IN_AUTOMATION=1 TF_PLUGIN_CACHE_DIR="$CIM_PLUGINS" \
      anfs_run_masked PROXMOX_VE_API_TOKEN PROXMOX_VE_API_SECRET -- \
      "${TOFU[@]}" -chdir="$WD" "$@" 2>&1 | tee >(sed -E 's/\x1b\[[0-9;]*[A-Za-z]//g' >> "$log") >&"$(cim_out_fd)"
    rc=${PIPESTATUS[0]}
    wait "$!" 2>/dev/null || true
  fi
  set -e
  printf '# exit %s\n' "$rc" >> "$log"
  return "$rc"
}

# tofu init, quietly unless it fails (the providers come from the shared cache)
cim_tofu_init() {
  mkdir -p "$CIM_PLUGINS"
  cim_tofu_run "$1" "$2" init init -input=false -backend-config=backend.hcl >/dev/null \
    || anfs_die "init failed for $1/$2: $(anfs_display "$LAST_LOG")"
}

# The API token, for the provider: CIM_PROXMOX_API_TOKEN from the environment (fnox, in
# production) wins; else the one the cluster layer makes and keeps (cim_cluster_token_file); else
# 69, naming cim cluster apply
cim_tofu_require_token() {
  local f
  if [[ -z "${CIM_PROXMOX_API_TOKEN:-}" ]]; then
    f="$(cim_cluster_token_file)"
    [[ -s "$f" ]] \
      || anfs_fail 69 "no API token for the cluster: cim cluster apply makes cim's own ($(anfs_display "$f")), or set CIM_PROXMOX_API_TOKEN (user@realm!name=secret, fnox)"
    CIM_PROXMOX_API_TOKEN="$(head -n1 "$f")"
  fi
  export PROXMOX_VE_API_TOKEN="$CIM_PROXMOX_API_TOKEN"
}

# Say once that a local state is the only record of what exists
cim_tofu_warn_local() {
  [[ "$BACKEND" == local && -z "${CIM_WARNED_LOCAL:-}" ]] || return 0
  CIM_WARNED_LOCAL=1
  anfs_warn "the state is local ($(anfs_display "$SITE_STATE/tofu")): it holds secrets and is the only record of what exists (site.yml's tofu.backend)"
}

# What an entry publishes: its outputs, as JSON ("" when there are none)
cim_tofu_outputs() {
  cim_tofu_cmd
  TF_IN_AUTOMATION=1 "${TOFU[@]}" -chdir="$WD" output -json entry 2>/dev/null || true
}

# A plan of an entry, saved as tfplan with the fingerprint it was made from (tfplan.fp, which
# also holds its counts): PLAN_ADD PLAN_CHANGE PLAN_DESTROY, from the plan's own summary.
# Usage: cim_tofu_plan <layer> <name> [plan args...]
cim_tofu_plan() {
  local layer="$1" name="$2" line
  shift 2
  rm -f "$WD/tfplan" "$WD/tfplan.fp"
  # a plan's (CIM_PLANNING) takes no state lock: that would write beside a local state; cim's own
  # lock keeps its other runs out
  ! ${CIM_PLANNING:-false} || set -- -lock=false "$@"
  CIM_QUIET=true cim_tofu_run "$layer" "$name" plan plan -input=false -out=tfplan "$@" || return 1
  PLAN_ADD=0 PLAN_CHANGE=0 PLAN_DESTROY=0
  line="$(grep -E '[0-9]+ to add, [0-9]+ to change, [0-9]+ to destroy' "$LAST_LOG" | tail -1 || true)"
  if [[ "$line" =~ ([0-9]+)\ to\ add,\ ([0-9]+)\ to\ change,\ ([0-9]+)\ to\ destroy ]]; then
    PLAN_ADD="${BASH_REMATCH[1]}" PLAN_CHANGE="${BASH_REMATCH[2]}" PLAN_DESTROY="${BASH_REMATCH[3]}"
  fi
  printf '%s %s %s %s\n' "$FP" "$PLAN_ADD" "$PLAN_CHANGE" "$PLAN_DESTROY" > "$WD/tfplan.fp"
}

# The changes a saved plan (<file> in the run directory) holds, one per line, "<actions>
# <address>" (create, update, delete, delete,create ...; no-op and read left out), sorted;
# non-zero when it does not read
cim_tofu_changes() {
  local json
  cim_tofu_cmd
  json="$(TF_IN_AUTOMATION=1 "${TOFU[@]}" -chdir="$WD" show -json "$1" 2>/dev/null)" || return 1
  yq -p=json -r '(.resource_changes // [])[] | select((.change.actions | join(",")) as $a | $a != "no-op" and $a != "read")
    | (.change.actions | join(",")) + " " + .address' <<< "$json" | LC_ALL=C sort
}

# True when <dir> (default WD) has a saved plan made from what the entry is made of now
# (cim_tofu_render first): PLAN_ADD PLAN_CHANGE PLAN_DESTROY are that plan's
cim_tofu_plan_fresh() {
  local d="${1:-$WD}" fp
  [[ -f "$d/tfplan" && -f "$d/tfplan.fp" ]] || return 1
  read -r fp PLAN_ADD PLAN_CHANGE PLAN_DESTROY < "$d/tfplan.fp"
  [[ "$fp" == "$FP" ]]
}

# Where cim plan keeps an entry's plan, for apply: its run directory in the site's cache
cim_tofu_plan_dir() {
  printf '%s\n' "$SITE_CACHE/tofu/$1/$2"
}

# An entry's saved plans gone, its run directory's (WD) and the one cim plan kept: after an
# apply or a destroy (passed or failed), the state has moved and neither holds
cim_tofu_plan_drop() {
  rm -f "$WD/tfplan" "$WD/tfplan.fp" "$WD/tfplan.step"
  rm -f "$(cim_tofu_plan_dir "$1" "$2")"/tfplan "$(cim_tofu_plan_dir "$1" "$2")"/tfplan.fp
}

# The plan's line: "+ <layer> <entry> <what>" (create), "~" (change), "-" (destroy: a plan that
# takes anything away), or nothing for no change. Into PLAN_LINES.
cim_tofu_plan_line() {
  local addr="$1 $2" what
  (( PLAN_ADD + PLAN_CHANGE + PLAN_DESTROY > 0 )) || return 0
  what="$PLAN_ADD to add, $PLAN_CHANGE to change, $PLAN_DESTROY to destroy"
  if (( PLAN_DESTROY > 0 )); then PLAN_LINES+=("- $addr $what")
  elif (( PLAN_CHANGE == 0 )); then PLAN_LINES+=("+ $addr $what")
  else PLAN_LINES+=("~ $addr $what")
  fi
}

# Wait until an address answers on ssh, CIM_WAIT seconds at most (0: do not wait)
cim_tofu_wait_ssh() {
  local ip="$1" until=$(( SECONDS + CIM_WAIT ))
  (( CIM_WAIT > 0 )) || return 0
  echo "  waiting for $ip to answer on ssh (up to ${CIM_WAIT}s)" >&2
  while (( SECONDS < until )); do
    timeout 3 bash -c "exec 3<>/dev/tcp/$ip/22" 2>/dev/null && return 0
    sleep 5
  done
  return 1
}

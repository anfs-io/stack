# csm: a service's run directory and OpenTofu. Each service gets a directory of its own,
# ~/.local/state/cm/<site>/csm/<service>/, made again before every run from what it is made of:
#
#   main.tf                    the root module: the provider, the backend type, the kind's module
#   site.auto.tfvars.json      the site's facts (csm_site_json)
#   service.auto.tfvars.json   the service's definition, services/<service>.yml
#   proxmox.auto.tfvars.json   the cluster's API endpoint (cm.yml)
#   backend.hcl                the backend's settings (cm.yml tofu.backend; never a secret)
#   csm.state                  what csm recorded: applied <epoch> <fp>, failed <epoch> <run>
#   logs/                      each run's output
#
# So it can be run by hand: tofu -chdir=<that directory> plan (csm service show prints it).
# Sourced by bin/csm; functions only.

# The OpenTofu csm runs, as words into TOFU (an array)
csm_tofu_cmd() {
  if [[ -n "$CSM_TOFU" ]]; then
    read -r -a TOFU <<< "$CSM_TOFU"
  else
    anfs_require mise "https://mise.jdx.dev, which core installs"
    TOFU=(mise x "opentofu@$CSM_TOFU_VERSION" -- tofu)
  fi
}

csm_service_file() { printf '%s\n' "$SITE_SERVICES/$1.yml"; }

# The services, one name per line, sorted
csm_services() {
  local f
  [[ -d "$SITE_SERVICES" ]] || return 0
  for f in "$SITE_SERVICES"/*.yml; do
    [[ -f "$f" ]] || continue
    f="${f##*/}"; printf '%s\n' "${f%.yml}"
  done | sort
}

csm_kinds() {
  local d
  for d in "$CSM_LIB"/tofu/services/*/; do
    [[ -f "$d/variables.tf" ]] && basename "$d"
  done
}

# A kind's one-line description: the first comment line of its main.tf, after "<kind>: "
csm_kind_description() {
  sed -n '1s/^# [a-z-]*: //p' "$CSM_LIB/tofu/services/$1/main.tf"
}

csm_require_service() {
  [[ "$1" =~ ^[a-z][a-z0-9-]*$ ]] || cli_usage_err "'$1' is not a service name"
  [[ -f "$(csm_service_file "$1")" ]] || anfs_die "$SITE_NAME has no service $1 (csm service ls; its definition would be services/$1.yml)"
}

csm_complete_services() {
  ( csm_site >/dev/null 2>&1 && csm_services ) 2>/dev/null || true
}

csm_complete_members() {
  local svc="${CLI_ARGS[0]:-}"
  [[ -n "$svc" ]] || return 0
  ( csm_site >/dev/null 2>&1 && yq -r '.members // {} | keys | .[]' "$(csm_service_file "$svc")" ) 2>/dev/null || true
}

# A service's kind, "" when its file does not say or does not read
csm_service_kind() { csm_yq .kind "$(csm_service_file "$1")"; }

# Why a service cannot be made, into REPLY ("" when it can)
csm_service_problem() {
  local f kind
  f="$(csm_service_file "$1")"
  REPLY=""
  if ! yq -e '.' "$f" >/dev/null 2>&1; then REPLY="services/$1.yml does not read as YAML"; return; fi
  kind="$(csm_service_kind "$1")"
  if [[ -z "$kind" ]]; then REPLY="services/$1.yml names no kind (csm service kinds)"
  elif [[ ! -d "$CSM_LIB/tofu/services/$kind" ]]; then REPLY="kind $kind is not one csm makes (csm service kinds)"
  fi
}

# The backend's settings: cm.yml's tofu.backend (type, config), with {site}, {tool} and {service}
# filled in; a state per service whichever it is (cm.md §5). Sets BACKEND (the type) and writes
# backend.hcl. Default: local, the state beside the run.
csm_backend() {
  local svc="$1" wd="$2" k v
  BACKEND="$(csm_yq '.tofu.backend.type' "$SITE_CONF")"
  [[ -n "$BACKEND" ]] || BACKEND=local
  case "$BACKEND" in
    local|s3|pg|http) ;;
    *) anfs_die "$(anfs_display "$SITE_CONF"): tofu.backend.type $BACKEND is not one csm sets up (local, s3, pg, http)" ;;
  esac
  {
    echo "# Made by csm from $(anfs_display "$SITE_CONF") (tofu.backend): remade on every run"
    case "$BACKEND" in
      local) printf 'path = "%s"\n' "$wd/terraform.tfstate" ;;
      s3)    yq -e '.tofu.backend.config.key' "$SITE_CONF" >/dev/null 2>&1 || printf 'key = "cm/%s/csm/%s.tfstate"\n' "$SITE_NAME" "$svc" ;;
      pg)    yq -e '.tofu.backend.config.schema_name' "$SITE_CONF" >/dev/null 2>&1 || printf 'schema_name = "csm_%s_%s"\n' "${SITE_NAME//-/_}" "${svc//-/_}" ;;
    esac
    while IFS=$'\t' read -r k v; do
      [[ -n "$k" ]] || continue
      v="${v//\{site\}/$SITE_NAME}"; v="${v//\{tool\}/csm}"; v="${v//\{service\}/$svc}"
      printf '%s = "%s"\n' "$k" "$v"
    done < <(yq -r '.tofu.backend.config // {} | to_entries | .[] | .key + "\t" + (.value | tostring)' "$SITE_CONF" 2>/dev/null)
  } > "$wd/backend.hcl"
}

# Make a service's run directory (csm_service_problem first). Sets WD and FP: the fingerprint of
# everything it is made from (the variables, the root module, the kind's and the shared modules'
# files), which is what applied records.
csm_render() {
  local svc="$1" kind rel
  kind="$(csm_service_kind "$svc")"
  WD="$CSM_SITE_STATE/$svc"
  mkdir -p "$WD/logs"
  rel="$(realpath -m --relative-to="$WD" "$CSM_LIB/tofu/services/$kind")"
  csm_backend "$svc" "$WD"
  cat > "$WD/main.tf" <<EOF
# Made by csm for $SITE_NAME/$svc, a $kind: remade on every run, never edited.
# Its definition: $(anfs_display "$(csm_service_file "$svc")"); its kind: $(anfs_display "$CSM_LIB/tofu/services/$kind").

terraform {
  required_version = ">= 1.10"
  required_providers {
    proxmox = { source = "bpg/proxmox", version = "$CSM_PROXMOX_PROVIDER" }
  }
  backend "$BACKEND" {}
}

variable "site" { type = any }
variable "service" { type = any }
variable "proxmox" {
  type = object({ endpoint = string, insecure = bool, ssh_user = string })
}

provider "proxmox" {
  # The cluster address (the node block's .x0, keepalived) unless cm.yml says otherwise
  endpoint = coalesce(var.proxmox.endpoint, "https://\${cidrhost(var.site.lan.cidr, var.site.ip_blocks["node"][0])}:8006/")
  insecure = var.proxmox.insecure
  # The API token is PROXMOX_VE_API_TOKEN, which csm sets from CSM_PROXMOX_API_TOKEN for the run.
  # Uploads (the members' cloud-init) go over ssh, through the site's agent: the site key alone.
  ssh {
    agent    = true
    username = var.proxmox.ssh_user
  }
}

module "service" {
  source  = "$rel"
  site    = var.site
  service = var.service
}

output "service" {
  value = module.service
}
EOF
  csm_site_json | yq -o=json -I=2 '{"site": .}' > "$WD/site.auto.tfvars.json"
  N="$svc" yq -o=json -I=2 '{"service": (. + {"name": strenv(N)})}' "$(csm_service_file "$svc")" > "$WD/service.auto.tfvars.json"
  USER_="$(csm_yq '.automation_user' "$SITE_INV/group_vars/all.yml")" yq -o=json -I=2 '{"proxmox": {
      "endpoint": (.csm.proxmox.endpoint // null),
      "insecure": (.csm.proxmox.insecure // true),
      "ssh_user": (.csm.proxmox.ssh_user // (strenv(USER_) | select(. != "")) // "ansible")}}' "$SITE_CONF" > "$WD/proxmox.auto.tfvars.json"
  FP="$( { cat "$WD"/*.auto.tfvars.json "$WD/main.tf" "$WD/backend.hcl"
           find "$CSM_LIB/tofu/services/$kind" "$CSM_LIB/tofu/modules" -type f \( -name '*.tf' -o -name '*.tftpl' \) \
             -not -path '*/.terraform/*' | sort | xargs cat
         } | sha256sum | cut -c1-16 )"
}

# What csm recorded for a service: the fact's line's fields after its name, or nothing
csm_state_get() {
  [[ -f "$CSM_SITE_STATE/$1/csm.state" ]] || return 0
  awk -v f="$2" '$1 == f { $1 = ""; sub(/^ /, ""); print }' "$CSM_SITE_STATE/$1/csm.state"
}

# Record a fact (no detail: forget it)
csm_state_put() {
  local svc="$1" fact="$2" detail="${3:-}" file="$CSM_SITE_STATE/$1/csm.state"
  mkdir -p "${file%/*}"
  { [[ ! -f "$file" ]] || awk -v f="$fact" '$1 != f' "$file"
    [[ -z "$detail" ]] || printf '%s %s %s\n' "$fact" "$(date +%s)" "$detail"
  } > "$file.new"
  mv "$file.new" "$file"
}

# A service's STATUS, NEXT and NEXT_CMD, and DETAIL for a person
csm_service_stage() {
  local svc="$1" applied failed fp_applied at_applied at_failed
  STATUS="" NEXT="-" NEXT_CMD="" DETAIL=""
  csm_service_problem "$svc"
  if [[ -n "$REPLY" ]]; then
    STATUS=invalid DETAIL="$REPLY" NEXT=fix
    return
  fi
  csm_render "$svc"
  applied="$(csm_state_get "$svc" applied)" failed="$(csm_state_get "$svc" failed)"
  read -r at_applied fp_applied <<< "$applied"
  read -r at_failed _ <<< "$failed"
  NEXT=apply NEXT_CMD="csm service apply $svc --site $SITE_NAME"
  if [[ -n "$failed" ]] && (( ${at_failed:-0} >= ${at_applied:-0} )); then
    STATUS=failed DETAIL="its last apply failed: csm service show $svc has the log"
  elif [[ -z "$applied" ]]; then
    STATUS=defined DETAIL="never applied"
  elif [[ "$fp_applied" != "$FP" ]]; then
    STATUS=changed DETAIL="what it is made from changed since its last apply: csm service plan $svc shows how"
  else
    STATUS=applied NEXT="-" NEXT_CMD="" DETAIL="as defined since $(date -d "@$at_applied" '+%F %H:%M')"
  fi
}

# Run OpenTofu in a service's directory, its output to the terminal and the run's log. Prints
# the command first. Returns tofu's status.
csm_run() {
  local svc="$1" run="$2" log rc
  shift 2
  csm_tofu_cmd
  log="$WD/logs/$(date +%Y%m%d-%H%M%S)-$run.log"
  LAST_LOG="$log"
  echo "+ ${TOFU[*]} -chdir=$(anfs_display "$WD") $*" >&2
  {
    echo "# csm $CSM_VERSION, $SITE_NAME/$svc, $run, $(date -Is)"
    echo "# ${TOFU[*]} -chdir=$WD $*"
  } > "$log"
  set +e
  TF_IN_AUTOMATION=1 TF_PLUGIN_CACHE_DIR="$CSM_TOOLS/plugins" \
    "${TOFU[@]}" -chdir="$WD" "$@" 2>&1 | tee >(sed -E 's/\x1b\[[0-9;]*[A-Za-z]//g' >> "$log")
  rc=${PIPESTATUS[0]}
  set -e
  wait "$!" 2>/dev/null || true
  printf '# exit %s\n' "$rc" >> "$log"
  return "$rc"
}

# tofu init, quietly unless it fails (the providers come from the shared cache)
csm_init() {
  local svc="$1"
  mkdir -p "$CSM_TOOLS/plugins"
  csm_run "$svc" init init -input=false -backend-config=backend.hcl >/dev/null \
    || anfs_die "tofu init failed for $svc: $(anfs_display "$LAST_LOG")"
}

# The API token, for the provider. A secret: from the environment only (fnox), never a file.
csm_require_token() {
  [[ -n "${CSM_PROXMOX_API_TOKEN:-}" ]] \
    || anfs_fail "$EX_UNAVAIL" "CSM_PROXMOX_API_TOKEN is not set: the cluster's API token for csm (user@realm!name=secret), from fnox in the site's directory"
  export PROXMOX_VE_API_TOKEN="$CSM_PROXMOX_API_TOKEN"
}

# The handover (cm.md §3): csm works on a cluster cim has handed over, nothing earlier
csm_require_handover() {
  if ! command -v cim >/dev/null; then
    anfs_warn "cim is not installed here: the cluster's handover (cim cluster verify) is not checked"
    return 0
  fi
  cim cluster verify --site "$SITE_NAME" >/dev/null 2>&1 \
    || anfs_fail 1 "$SITE_NAME's cluster is not handed over yet: cim cluster verify --site $SITE_NAME says what is missing"
}

# Wait until an address answers on ssh, CSM_WAIT seconds at most (0: do not wait)
csm_wait_ssh() {
  local ip="$1" until=$(( SECONDS + CSM_WAIT ))
  (( CSM_WAIT > 0 )) || return 0
  echo "  waiting for $ip to answer on ssh (up to ${CSM_WAIT}s)" >&2
  while (( SECONDS < until )); do
    timeout 3 bash -c "exec 3<>/dev/tcp/$ip/22" 2>/dev/null && return 0
    sleep 5
  done
  return 1
}

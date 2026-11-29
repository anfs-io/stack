# cim: the toolchain this machine needs, whatever the site: the tools cim runs, its own Ansible
# venv and collections (pinned, in CIM_DATA_DIR: venv/, collections/), OpenTofu through mise
# (pinned) and its providers' cache (plugins/). No site, and never a key. Sourced by cim.sh;
# functions only.

# The pins a part of the toolchain was made from: a digest of its requirements file (and the
# Python, for the venv), kept beside what was made
# shellcheck disable=SC2034 # its globals are the library's and the commands' (cim.sh)
cim_pins_of() {
  { cat "$1"; printf '%s\n' "${2:-}"; } | sha256sum | awk '{ print $1 }'
}

SETUP_ROWS="" SETUP_RC=0
cim_setup_row() {
  SETUP_ROWS+="$(anfs_row "$@")"$'\n'
}

# The tools cim runs: one row each, and exit 69 later for a missing one
cim_setup_tools() {
  local tool how v
  local -A why=(
    [nmap]="discovery's ARP scan (stack/network-tools)"
    [yq]="reads and edits the site's files (mikefarah's; core installs it)"
    [ssh-keygen]="the site's key (OpenSSH)"
    [ssh-agent]="the site's agent (OpenSSH)"
  )
  if ! command -v mise >/dev/null 2>&1; then
    cim_setup_row uv missing "mise is missing (core/anfs installs it); cim runs uv $CIM_UV_VERSION through it"
    cim_setup_row tofu missing "mise is missing (core/anfs installs it); cim runs OpenTofu $CIM_PIN_TOFU through it"
    SETUP_RC=69
  else
    if ! "${CIM_UV[@]}" --version >/dev/null 2>&1; then
      cim_setup_row uv missing "mise could not run uv@$CIM_UV_VERSION (mise install uv@$CIM_UV_VERSION)"
      SETUP_RC=69
    else
      cim_setup_row uv ok "uv $CIM_UV_VERSION through mise: makes cim's Ansible venv"
    fi
    cim_tofu_cmd
    if v="$("${TOFU[@]}" version 2>/dev/null | head -1)" && [[ -n "$v" ]]; then
      cim_setup_row tofu ok "$v through mise: the network's and the services' runs"
    else
      cim_setup_row tofu missing "mise could not run opentofu@$CIM_PIN_TOFU (mise install opentofu@$CIM_PIN_TOFU)"
      SETUP_RC=69
    fi
  fi
  for tool in nmap yq ssh-keygen ssh-agent; do
    how="${why[$tool]}"
    if ! command -v "$tool" >/dev/null 2>&1; then
      cim_setup_row "$tool" missing "$how"
      SETUP_RC=69
    elif [[ "$tool" == yq ]] && ! yq --version 2>&1 | grep -q mikefarah; then
      cim_setup_row yq wrong "not mikefarah's yq: $how"
      SETUP_RC=69
    else
      cim_setup_row "$tool" ok "$how"
    fi
  done
}

# cim's venv: ansible-core and its Python packages, from ansible/requirements.txt
cim_setup_venv() {
  local dry="$1" req="$CIM_LIB_DIR/ansible/requirements.txt" pins have="" what
  pins="$(cim_pins_of "$req" "$CIM_PYTHON")"
  [[ ! -f "$CIM_VENV/.cim-pins" ]] || have="$(cat "$CIM_VENV/.cim-pins")"
  if [[ "$have" == "$pins" && -x "$CIM_VENV/bin/ansible-playbook" ]]; then
    cim_setup_row venv ok "$("$CIM_VENV/bin/ansible-playbook" --version 2>/dev/null | head -n1), $(anfs_display "$CIM_VENV")"
    return 0
  fi
  what=made
  [[ -z "$have" ]] || what=updated
  if $dry; then
    cim_setup_row venv "would be $what" "Python $CIM_PYTHON, $(anfs_display "$req") into $(anfs_display "$CIM_VENV")"
    return 0
  fi
  "${CIM_UV[@]}" --version >/dev/null 2>&1 || { cim_setup_row venv "not made" "uv is missing"; return 0; }
  rm -rf "${CIM_VENV:?}"
  mkdir -p "$CIM_DATA_DIR"
  cim_run "${CIM_UV[@]}" venv --quiet --python "$CIM_PYTHON" "$CIM_VENV" >&2 || anfs_die "uv could not make the venv"
  cim_run "${CIM_UV[@]}" pip install --quiet --python "$CIM_VENV/bin/python" -r "$req" >&2 || anfs_die "uv could not install $(anfs_display "$req")"
  printf '%s\n' "$pins" > "$CIM_VENV/.cim-pins"
  cim_setup_row venv "$what" "$("$CIM_VENV/bin/ansible-playbook" --version 2>/dev/null | head -n1), $(anfs_display "$CIM_VENV")"
}

# The Ansible collections the plays use, from ansible/requirements.yml
cim_setup_collections() {
  local dry="$1" req="$CIM_LIB_DIR/ansible/requirements.yml" pins have="" what
  pins="$(cim_pins_of "$req")"
  [[ ! -f "$CIM_COLLECTIONS/.cim-pins" ]] || have="$(cat "$CIM_COLLECTIONS/.cim-pins")"
  if [[ "$have" == "$pins" ]]; then
    cim_setup_row collections ok "$(yq -r '[.collections[] | .name + " " + .version] | join(", ")' "$req"), $(anfs_display "$CIM_COLLECTIONS")"
    return 0
  fi
  what=installed
  [[ -z "$have" ]] || what=updated
  if $dry || [[ ! -x "$CIM_VENV/bin/ansible-galaxy" ]]; then
    cim_setup_row collections "would be $what" "$(anfs_display "$req") into $(anfs_display "$CIM_COLLECTIONS")"
    return 0
  fi
  mkdir -p "$CIM_COLLECTIONS"
  cim_run env ANSIBLE_COLLECTIONS_PATH="$CIM_COLLECTIONS" "$CIM_VENV/bin/ansible-galaxy" collection install --force -r "$req" -p "$CIM_COLLECTIONS" >&2 \
    || anfs_die "ansible-galaxy could not install $(anfs_display "$req")"
  printf '%s\n' "$pins" > "$CIM_COLLECTIONS/.cim-pins"
  cim_setup_row collections "$what" "$(yq -r '[.collections[] | .name + " " + .version] | join(", ")' "$req"), $(anfs_display "$CIM_COLLECTIONS")"
}

# The providers' cache every network and service run shares (tofu init fills it)
cim_setup_plugins() {
  local dry="$1"
  if [[ -d "$CIM_PLUGINS" ]]; then
    cim_setup_row plugins ok "bpg/proxmox $CIM_PIN_PROXMOX when a run first needs it, $(anfs_display "$CIM_PLUGINS")"
  elif $dry; then
    cim_setup_row plugins "would be made" "$(anfs_display "$CIM_PLUGINS")"
  else
    mkdir -p "$CIM_PLUGINS"
    cim_setup_row plugins made "$(anfs_display "$CIM_PLUGINS")"
  fi
}

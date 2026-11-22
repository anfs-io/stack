# chm: setup. The tools chm runs, its own Ansible venv and collections (pinned, in its toolchain
# directory, cm_tool_data chm: ~/.local/share/cm/chm), and the site's key (cm's library makes it,
# as cm site key --generate does). Sourced by bin/chm; functions only.

CHM_TOOLDATA="$(cm_tool_data chm)"
CHM_VENV="$CHM_TOOLDATA/venv"
# uv, pinned, run through mise (a core anfs component): nothing global is set on the machine
CHM_UV=(mise x "uv@$CHM_UV_VERSION" -- uv)
CHM_COLLECTIONS="$CHM_TOOLDATA/collections"

# A command line as a person would type it: a word is quoted only when it needs to be, and a path
# under $HOME starts with ~/ (which the shell expands again when it is pasted)
chm_cmdline() {
  local a out="" q="'"
  for a in "$@"; do
    [[ "$a" != "$HOME"/* || ! "${a#"$HOME"/}" =~ ^[A-Za-z0-9_./=:,@%+-]+$ ]] || a="~/${a#"$HOME"/}"
    if [[ "$a" =~ ^[A-Za-z0-9_./=:,@%+~-]+$ ]]; then out+="$a "
    else out+="$q${a//$q/$q\\$q$q}$q "
    fi
  done
  printf '%s\n' "${out% }"
}

# Print a command as it is run, then run it: every action says what it does (chm.md, principles)
chm_run() {
  printf '$ %s\n' "$(chm_cmdline "$@")" >&2
  "$@"
}

# The pins a part of the toolchain was made from: a digest of its requirements file (and the
# Python, for the venv), kept beside what was made
chm_pins_of() {
  { cat "$1"; printf '%s\n' "${2:-}"; } | sha256sum | awk '{ print $1 }'
}

SETUP_ROWS="" SETUP_RC=0
setup_row() {
  SETUP_ROWS+="$(anfs_row "$@")"$'\n'
}

# The tools chm runs: one row each, and exit 69 later for a missing one
setup_tools() {
  local tool how
  local -A why=(
    [nmap]="discovery's ARP scan (stack/network-tools)"
    [yq]="reads and edits the inventory (mikefarah's; core installs it)"
    [ssh-keygen]="the site's key (OpenSSH)"
    [ssh-agent]="a key agent of chm's own per run (OpenSSH)"
  )
  if ! command -v mise >/dev/null 2>&1; then
    setup_row uv missing "mise is missing (core/anfs installs it); chm runs uv $CHM_UV_VERSION through it"
    SETUP_RC=$EX_UNAVAIL
  elif ! "${CHM_UV[@]}" --version >/dev/null 2>&1; then
    setup_row uv missing "mise could not run uv@$CHM_UV_VERSION (mise install uv@$CHM_UV_VERSION)"
    SETUP_RC=$EX_UNAVAIL
  else
    setup_row uv ok "uv $CHM_UV_VERSION through mise: makes chm's Ansible venv"
  fi
  for tool in nmap yq ssh-keygen ssh-agent; do
    how="${why[$tool]}"
    if ! command -v "$tool" >/dev/null 2>&1; then
      setup_row "$tool" missing "$how"
      SETUP_RC=$EX_UNAVAIL
    elif [[ "$tool" == yq ]] && ! yq --version 2>&1 | grep -q mikefarah; then
      setup_row yq wrong "not mikefarah's yq: $how"
      SETUP_RC=$EX_UNAVAIL
    else
      setup_row "$tool" ok "$how"
    fi
  done
}

# chm's venv: ansible-core and its Python packages, from ansible/requirements.txt
setup_venv() {
  local dry="$1" req="$CHM_LIB/ansible/requirements.txt" pins have="" what
  pins="$(chm_pins_of "$req" "$CHM_PYTHON")"
  [[ ! -f "$CHM_VENV/.chm-pins" ]] || have="$(cat "$CHM_VENV/.chm-pins")"
  if [[ "$have" == "$pins" && -x "$CHM_VENV/bin/ansible-playbook" ]]; then
    setup_row venv ok "$("$CHM_VENV/bin/ansible-playbook" --version 2>/dev/null | head -n1), $(anfs_display "$CHM_VENV")"
    return 0
  fi
  what=made
  [[ -z "$have" ]] || what=updated
  if $dry; then
    setup_row venv "would be $what" "Python $CHM_PYTHON, $(anfs_display "$req") into $(anfs_display "$CHM_VENV")"
    return 0
  fi
  "${CHM_UV[@]}" --version >/dev/null 2>&1 || { setup_row venv "not made" "uv is missing"; return 0; }
  rm -rf "${CHM_VENV:?}"
  mkdir -p "$CHM_TOOLDATA"
  chm_run "${CHM_UV[@]}" venv --quiet --python "$CHM_PYTHON" "$CHM_VENV" >&2 || anfs_die "uv could not make the venv"
  chm_run "${CHM_UV[@]}" pip install --quiet --python "$CHM_VENV/bin/python" -r "$req" >&2 || anfs_die "uv could not install $(anfs_display "$req")"
  printf '%s\n' "$pins" > "$CHM_VENV/.chm-pins"
  setup_row venv "$what" "$("$CHM_VENV/bin/ansible-playbook" --version 2>/dev/null | head -n1), $(anfs_display "$CHM_VENV")"
}

# The Ansible collections the plays use, from ansible/requirements.yml
setup_collections() {
  local dry="$1" req="$CHM_LIB/ansible/requirements.yml" pins have="" what
  pins="$(chm_pins_of "$req")"
  [[ ! -f "$CHM_COLLECTIONS/.chm-pins" ]] || have="$(cat "$CHM_COLLECTIONS/.chm-pins")"
  if [[ "$have" == "$pins" ]]; then
    setup_row collections ok "$(yq -r '[.collections[] | .name + " " + .version] | join(", ")' "$req"), $(anfs_display "$CHM_COLLECTIONS")"
    return 0
  fi
  what=installed
  [[ -z "$have" ]] || what=updated
  if $dry || [[ ! -x "$CHM_VENV/bin/ansible-galaxy" ]]; then
    setup_row collections "would be $what" "$(anfs_display "$req") into $(anfs_display "$CHM_COLLECTIONS")"
    return 0
  fi
  mkdir -p "$CHM_COLLECTIONS"
  chm_run env ANSIBLE_COLLECTIONS_PATH="$CHM_COLLECTIONS" "$CHM_VENV/bin/ansible-galaxy" collection install --force -r "$req" -p "$CHM_COLLECTIONS" >&2 \
    || anfs_die "ansible-galaxy could not install $(anfs_display "$req")"
  printf '%s\n' "$pins" > "$CHM_COLLECTIONS/.chm-pins"
  setup_row collections "$what" "$(yq -r '[.collections[] | .name + " " + .version] | join(", ")' "$req"), $(anfs_display "$CHM_COLLECTIONS")"
}

# The site's key, when a site is found: made when there is none (as cm site key --generate
# makes it), and its host entries written
setup_key() {
  local dry="$1"
  if ! ( chm_site >/dev/null 2>&1 ); then
    setup_row key "no site" "no site found here: chm setup --site <site> sets up its key"
    return 0
  fi
  chm_site
  cm_key_resolve
  if [[ "$KEY_SOURCE" == none ]]; then
    if $dry; then
      setup_row key "would be made" "$SITE_NAME: $(anfs_display "$(cm_key_file)"), its public key added to $(anfs_display "$(cm_key_authorized_file)")"
      return 0
    fi
    cm_key_generate
    cm_key_resolve
    setup_row key made "$SITE_NAME: $(cm_key_summary)"
    return 0
  fi
  $dry || chm_ssh_config_write
  if $KEY_AUTHORIZED; then
    setup_row key ok "$SITE_NAME: $(cm_key_summary)"
  else
    setup_row key "not authorized" "$SITE_NAME: $(cm_key_summary)"
    [[ $SETUP_RC -ne 0 ]] || SETUP_RC=1
  fi
}

cmd_setup() {
  local dry="${CLI_OPT[dry-run]:-false}"
  cm_require_yq
  setup_tools
  setup_venv "$dry"
  setup_collections "$dry"
  setup_key "$dry"
  printf '%s' "$SETUP_ROWS" | anfs_table "ITEM STATUS DETAIL" "item status detail"
  return "$SETUP_RC"
}

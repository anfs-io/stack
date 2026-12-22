# ssh

post_install() {
  if [[ -n "${PPM_SSH_AUTHORIZED_KEYS_URL:-}" && ! -f "$HOME/.ssh/authorized_keys" ]]; then
    mkdir -p "$HOME/.ssh"
    chmod 700 "$HOME/.ssh"
    curl -fsSL -o "$HOME/.ssh/authorized_keys" "$PPM_SSH_AUTHORIZED_KEYS_URL"
    chmod 600 "$HOME/.ssh/authorized_keys"
  fi
  _ssh_include_add
}

# The one line this package writes into your own ~/.ssh/config, neither a link nor a copy (a
# package.yml's links: and files: cannot say it): a candidate for a setup: key later. What the
# install found is recorded (_ssh_include_record), so the remove takes back only what it added:
# the line, and the file only when the install made it and nothing else is in it now. No other
# file in ~/.ssh is touched.
_SSH_INCLUDE="Include config.d/*.conf"

_ssh_include_record() { printf '%s/ssh/include\n' "${XDG_STATE_HOME:-$HOME/.local/state}"; }

# The record says `added` (the line was not there) and `created` (nor was the file). Written once:
# an install over an install keeps the first one's answer
_ssh_include_add() {
  local config="$HOME/.ssh/config" record
  record=$(_ssh_include_record)
  if [[ ! -f "$record" ]]; then
    mkdir -p "${record%/*}"
    {
      [[ -e "$config" || -L "$config" ]] || echo created
      grep -qxF "$_SSH_INCLUDE" "$config" 2>/dev/null || echo added
    } > "$record"
  fi
  _ssh_include_prepend "$config"
}

# First in the file, not last: ssh reads a line after a Host or Match as that block's, so an
# appended Include would read config.d for the last host only; and ssh keeps the first value it
# reads, so a Host * above it would win over every fragment. Written back in place, so the file
# keeps its mode (and a link its target); the line only when it is missing anywhere.
_ssh_include_prepend() {
  local config="$1" tmp
  if grep -qxF "$_SSH_INCLUDE" "$config" 2>/dev/null; then return 0; fi
  mkdir -p "${config%/*}"
  tmp=$(mktemp)
  { printf '%s\n' "$_SSH_INCLUDE"; [[ ! -f "$config" ]] || cat "$config"; } > "$tmp"
  cat "$tmp" > "$config"
  rm -f "$tmp"
}

# No record (installed before there was one): the line may be yours, so it stays
_ssh_include_remove() {
  local config="$HOME/.ssh/config" record
  record=$(_ssh_include_record)
  [[ -f "$record" ]] || return 0
  if grep -qx added "$record" && [[ -f "$config" ]]; then
    # Not remove_from_file: its sed address breaks on the / in the line under GNU sed. Written
    # back in place, so the file keeps its mode (and a link its target)
    if grep -qxF "$_SSH_INCLUDE" "$config"; then
      { grep -vxF "$_SSH_INCLUDE" "$config" || true; } > "$record.config" &&
        cat "$record.config" > "$config"
      rm -f "$record.config"
    fi
    if grep -qx created "$record" && [[ ! -L "$config" && ! -s "$config" ]]; then
      rm -f "$config"
    fi
  fi
  rm -f "$record"
  rmdir "${record%/*}" 2>/dev/null || true
}

post_remove() {
  _ssh_include_remove
}

# --- anfs onboard (the contract: anfs/ppm's lib/ppm/onboard.sh) ---------------------------------
#   key      an ssh key to be you with: one in ~/.ssh, one your forwarded agent holds, or a new one
#            here
#   access   in an ssh session: offer the agent's keys for this machine's authorized_keys

_ssh_fingerprint() { ssh-keygen -lf /dev/stdin <<< "$1" 2>/dev/null | awk '{print $2}'; }

# The public key of one kind, or nothing: existing (in ~/.ssh, ed25519 first) or agent (the first
# the agent offers; without keys ssh-add fails and says so on stdout)
_ssh_key_find() {
  local file keys
  case "$1" in
    existing|local)
      for file in "$HOME/.ssh/id_ed25519.pub" "$HOME"/.ssh/*.pub; do
        [[ -f "$file" ]] || continue
        head -n 1 "$file"
        return 0
      done
      ;;
    agent)
      keys=$(ssh-add -L 2>/dev/null) || return 0
      head -n 1 <<< "$keys"
      ;;
  esac
}

onboard_key_detect() {
  local kind pubkey source k
  kind=$(onboard_opt key)
  case "$kind" in
    ""|agent|existing|local) ;;
    skip) onboard_state skip; onboard_detail "skipped (--key skip)"; return 0 ;;
    *) echo "ppm: --key is agent, existing, local or skip, not '$kind'" >&2; exit 64 ;;
  esac
  pubkey="" source=""
  for k in ${kind:-existing agent}; do
    pubkey=$(_ssh_key_find "$k")
    [[ -z "$pubkey" ]] || { source="$k"; break; }
  done
  if [[ -z "$pubkey" ]]; then
    onboard_detail "no ssh key${kind:+ ($kind)}"
    return 1
  fi
  onboard_set pubkey "$pubkey"
  onboard_set key_source "$source"
  onboard_detail "$(_ssh_fingerprint "$pubkey") ($source)"
}

onboard_key() {
  local kind file="$HOME/.ssh/id_ed25519"
  local -a args=()
  ! onboard_key_detect || return 0
  kind=$(onboard_opt key)
  if [[ -z "$kind" ]]; then
    onboard_choose key "No ssh key found" "local: create ${file/#$HOME/~}" "skip: none for now"
    kind="$REPLY"
  fi
  case "$kind" in
    local)
      mkdir -p "$HOME/.ssh"
      chmod 700 "$HOME/.ssh"
      args=(-q -t ed25519 -f "$file" -C "$(id -un)@$(hostname -s)")
      # ssh-keygen asks for a passphrase itself; with nobody to ask there is none
      if onboard_yes || [[ ! -t 0 ]]; then args+=(-N ""); fi
      ssh-keygen "${args[@]}" || anfs_die "ssh-keygen failed"
      ;;
    skip)
      onboard_state skip
      onboard_detail "skipped"
      return 0
      ;;
    *)
      # agent, existing: there to be used, never made here
      return 1
      ;;
  esac
  onboard_key_detect
}

# The agent's keys this machine does not accept yet, one per line. Only in an ssh session: that is
# when the agent is the one the person logged in from.
_ssh_access_new() {
  local auth="$HOME/.ssh/authorized_keys" keys line blob
  [[ -n "${SSH_CONNECTION:-}" ]] || return 0
  keys=$(ssh-add -L 2>/dev/null) || return 0
  while IFS= read -r line; do
    blob=$(awk '{print $2}' <<< "$line")
    [[ -n "$blob" ]] || continue
    if [[ -f "$auth" ]] && grep -qF -- "$blob" "$auth"; then continue; fi
    printf '%s\n' "$line"
  done <<< "$keys"
}

onboard_access_detect() {
  local new
  if [[ -z "${SSH_CONNECTION:-}" ]]; then
    onboard_state n/a
    onboard_detail "not an ssh session"
    return 0
  fi
  new=$(_ssh_access_new)
  if [[ -z "$new" ]]; then
    onboard_detail "no agent key to add to authorized_keys"
    return 0
  fi
  onboard_state optional
  onboard_detail "$(grep -c . <<< "$new") agent key(s) not in authorized_keys (--authorize)"
  return 1
}

# Never on -y alone: who may log in to this machine is answered key by key, or named with --authorize
onboard_access() {
  local auth="$HOME/.ssh/authorized_keys" wanted new line fp add added=0
  ! onboard_access_detect || return 0
  wanted=$(onboard_opt authorize)
  wanted="${wanted// /$'\n'}"
  new=$(_ssh_access_new)

  while IFS= read -r -u 3 line; do
    [[ -n "$line" ]] || continue
    fp=$(_ssh_fingerprint "$line")
    add=false
    if [[ -n "$wanted" ]]; then
      if grep -qxF -e all -e "$fp" <<< "$wanted"; then add=true; fi
    elif onboard_confirm "Let $fp ($(awk '{print $1, $3}' <<< "$line")) log in to this machine as $(id -un)"; then
      add=true
    fi
    $add || continue
    mkdir -p "$HOME/.ssh"
    chmod 700 "$HOME/.ssh"
    printf '%s\n' "$line" >> "$auth"
    chmod 600 "$auth"
    added=$((added + 1))
  done 3<<< "$new"

  onboard_access_detect || true
  [[ $added -eq 0 ]] || onboard_detail "$added key(s) added to authorized_keys"
}

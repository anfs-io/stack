# cim: the site's SSH key. One key pair per site: the private key from CIM_SSH_PRIVATE_KEY (the
# normal case: 1Password via fnox), else the key file cim keeps for the site (DATA: a key is
# content a tool manages), $CIM_DATA_HOME/<site>/ssh/id_ed25519; the public keys the site allows
# in its repo, ssh/authorized_keys. Sourced by bin/cim; functions only.

# The fallback key file of the current site
cim_key_file() {
  printf '%s\n' "$CIM_DATA_HOME/$SITE_NAME/ssh/id_ed25519"
}

# Where cim 0.1's first cut kept it: moved to cim_key_file the first time it is looked for
cim_key_file_old() {
  printf '%s\n' "$HOME/.ssh/cim-${SITE_NAME}_ed25519"
}

# A key file at the old place, and none at the new: moved (with its public half), said once
cim_key_migrate() {
  local new old
  new="$(cim_key_file)" old="$(cim_key_file_old)"
  [[ ! -e "$new" && -f "$old" ]] || return 0
  mkdir -p "${new%/*}" && chmod 700 "${new%/*}" "${new%/*/*}"
  mv "$old" "$new" || anfs_die "could not move $(anfs_display "$old") to $(anfs_display "$new")"
  [[ ! -f "$old.pub" ]] || mv "$old.pub" "$new.pub"
  anfs_warn "moved $SITE_NAME's key from $(anfs_display "$old") to $(anfs_display "$new") (cim keeps its keys with its data)"
}

cim_key_authorized_file() {
  printf '%s\n' "$SITE_DIR/ssh/authorized_keys"
}

# The public key ("<type> <base64>") of a private key read from stdin, into REPLY; 1 when it is
# not a key (or has a passphrase). The key goes through a file only ssh-keygen reads, mode 600,
# in a directory of its own, removed at once.
cim_key_public_of_stdin() {
  local tmp rc=0
  tmp="$(mktemp -d)" || return 1
  ( umask 077; cat > "$tmp/key"; printf '\n' >> "$tmp/key" )
  REPLY="$(ssh-keygen -y -P "" -f "$tmp/key" 2>/dev/null | awk '{ print $1, $2 }')" || rc=1
  rm -rf "${tmp:?}"
  [[ $rc -eq 0 && -n "$REPLY" ]]
}

# True when <public key> ("<type> <base64>") is one of the site's authorized keys
cim_key_is_authorized() {
  local file
  file="$(cim_key_authorized_file)"
  [[ -f "$file" ]] || return 1
  # a line may carry options before the key: match the type and the key anywhere in it
  awk -v k="${1#* }" '!/^[[:space:]]*#/ { for (i = 1; i <= NF; i++) if ($i == k) { found = 1 } } END { exit !found }' "$file"
}

# The number of keys in the site's authorized_keys
cim_key_count() {
  local file
  file="$(cim_key_authorized_file)"
  [[ -f "$file" ]] || { echo 0; return; }
  grep -cvE '^[[:space:]]*(#|$)' "$file" || true
}

# Where the site's private key comes from, and whether the site allows it. Sets KEY_SOURCE
# (env, file or none), KEY_FILE (for file), KEY_PUB, KEY_FP (its fingerprint) and KEY_AUTHORIZED
# (true, false). An unreadable key is a failure (exit 1): cim would not get in with it.
cim_key_resolve() {
  KEY_SOURCE=none KEY_FILE="" KEY_PUB="" KEY_FP="" KEY_AUTHORIZED=false
  if [[ -n "${CIM_SSH_PRIVATE_KEY:-}" ]]; then
    KEY_SOURCE=env
    # a here-string, not a pipe: a pipe would run the function in a subshell and lose REPLY
    cim_key_public_of_stdin <<< "$CIM_SSH_PRIVATE_KEY" \
      || anfs_die "CIM_SSH_PRIVATE_KEY is not a private key ssh-keygen can read (without a passphrase)"
  else
    cim_key_migrate
    KEY_FILE="$(cim_key_file)"
    [[ -f "$KEY_FILE" ]] || return 0
    KEY_SOURCE=file
    cim_key_public_of_stdin < "$KEY_FILE" || anfs_die "$(anfs_display "$KEY_FILE") is not a private key ssh-keygen can read (without a passphrase)"
  fi
  KEY_PUB="$REPLY"
  KEY_FP="$(printf '%s\n' "$KEY_PUB" | ssh-keygen -lf - 2>/dev/null | awk '{ print $2 }')"
  if cim_key_is_authorized "$KEY_PUB"; then KEY_AUTHORIZED=true; fi
}

# One line on the key, for a person (cim_key_resolve first)
cim_key_summary() {
  local where
  case "$KEY_SOURCE" in
    none) echo "none: cim setup makes $(anfs_display "$(cim_key_file)")"; return ;;
    env) where="CIM_SSH_PRIVATE_KEY" ;;
    file) where="$(anfs_display "$KEY_FILE")" ;;
  esac
  if $KEY_AUTHORIZED; then
    echo "$KEY_FP from $where, in the site's ssh/authorized_keys ($(cim_key_count) keys)"
  else
    echo "$KEY_FP from $where, NOT in the site's ssh/authorized_keys: cim would lock itself out"
  fi
}

# Make the site's key file and add its public key to the site's authorized_keys
cim_key_generate() {
  local file pub auth
  file="$(cim_key_file)" auth="$(cim_key_authorized_file)"
  [[ ! -e "$file" ]] || anfs_fail "$EX_EXISTS" "$(anfs_display "$file") exists; cim never replaces a key"
  anfs_require ssh-keygen "OpenSSH, which stack/ssh installs"
  mkdir -p "${file%/*}" && chmod 700 "${file%/*}" "${file%/*/*}"
  ssh-keygen -q -t ed25519 -N "" -C "cim@$SITE_NAME" -f "$file" || anfs_die "ssh-keygen could not make $(anfs_display "$file")"
  pub="$(cat "$file.pub")"
  mkdir -p "${auth%/*}"
  printf '%s\n' "$pub" >> "$auth"
  echo "Made $(anfs_display "$file") (ed25519, no passphrase) and added its public key to $(anfs_display "$auth"): commit that file." >&2
  echo "To keep the key in 1Password instead: store the private key there and have fnox set CIM_SSH_PRIVATE_KEY from it; the file is then only a fallback, and may go." >&2
}

cmd_site_key() {
  local generate="${CLI_OPT[generate]:-false}" dry="${CLI_OPT[dry-run]:-false}"
  cim_site "${1:-}"
  cim_key_resolve
  if [[ "$KEY_SOURCE" == none ]] && $generate; then
    if $dry; then
      anfs_json_on || anfs_info "Would make $(anfs_display "$(cim_key_file)") and add its public key to $(anfs_display "$(cim_key_authorized_file)")"
      anfs_result site "$SITE_NAME" source none file "$(cim_key_file)" key "" authorized false keys "$(cim_key_count)" action "would generate"
      return 0
    fi
    cim_key_generate
    cim_key_resolve
  fi
  if anfs_json_on; then
    anfs_result site "$SITE_NAME" source "$KEY_SOURCE" file "$KEY_FILE" key "$KEY_FP" authorized "$KEY_AUTHORIZED" keys "$(cim_key_count)"
  else
    anfs_info "$SITE_NAME: $(cim_key_summary)"
  fi
  [[ "$KEY_SOURCE" != none ]] || exit 1
  $KEY_AUTHORIZED || exit 1
}

# cm: the site's SSH key. One key pair per site: the private key from CM_SSH_PRIVATE_KEY (the
# normal case: 1Password via fnox), else the key file cm keeps for the site (DATA: a key is
# content a tool manages), $SITE_DATA/ssh/id_ed25519; the public keys the site allows in its
# repo, ssh/authorized_keys. Sourced by cm.sh; functions only. The secret is never printed.

# The fallback key file of the current site
cm_key_file() {
  printf '%s\n' "$SITE_DATA/ssh/id_ed25519"
}

cm_key_authorized_file() {
  printf '%s\n' "$SITE_DIR/ssh/authorized_keys"
}

# The public key ("<type> <base64>") of a private key read from stdin, into REPLY; 1 when it is
# not a key (or has a passphrase). The key goes through a file only ssh-keygen reads, mode 600,
# in a directory of its own, removed at once.
cm_key_public_of_stdin() {
  local tmp rc=0
  tmp="$(mktemp -d)" || return 1
  ( umask 077; cat > "$tmp/key"; printf '\n' >> "$tmp/key" )
  REPLY="$(ssh-keygen -y -P "" -f "$tmp/key" 2>/dev/null | awk '{ print $1, $2 }')" || rc=1
  rm -rf "${tmp:?}"
  [[ $rc -eq 0 && -n "$REPLY" ]]
}

# True when <public key> ("<type> <base64>") is one of the site's authorized keys
cm_key_is_authorized() {
  local file
  file="$(cm_key_authorized_file)"
  [[ -f "$file" ]] || return 1
  # a line may carry options before the key: match the key anywhere in it
  awk -v k="${1#* }" '!/^[[:space:]]*#/ { for (i = 1; i <= NF; i++) if ($i == k) { found = 1 } } END { exit !found }' "$file"
}

# The number of keys in the site's authorized_keys
cm_key_count() {
  local file
  file="$(cm_key_authorized_file)"
  [[ -f "$file" ]] || { echo 0; return; }
  grep -cvE '^[[:space:]]*(#|$)' "$file" || true
}

# Where the site's private key comes from, and whether the site allows it (cm_site first). Sets
# KEY_SOURCE (env, file or none), KEY_FILE (for file), KEY_PUB, KEY_FP (its fingerprint) and
# KEY_AUTHORIZED (true, false). An unreadable key is a failure (exit 1): no host would take it.
cm_key_resolve() {
  KEY_SOURCE=none KEY_FILE="" KEY_PUB="" KEY_FP="" KEY_AUTHORIZED=false
  if [[ -n "${CM_SSH_PRIVATE_KEY:-}" ]]; then
    KEY_SOURCE=env
    # a here-string, not a pipe: a pipe would run the function in a subshell and lose REPLY
    cm_key_public_of_stdin <<< "$CM_SSH_PRIVATE_KEY" \
      || anfs_die "CM_SSH_PRIVATE_KEY is not a private key ssh-keygen can read (without a passphrase)"
  else
    KEY_FILE="$(cm_key_file)"
    [[ -f "$KEY_FILE" ]] || return 0
    KEY_SOURCE=file
    cm_key_public_of_stdin < "$KEY_FILE" || anfs_die "$(anfs_display "$KEY_FILE") is not a private key ssh-keygen can read (without a passphrase)"
  fi
  KEY_PUB="$REPLY"
  KEY_FP="$(printf '%s\n' "$KEY_PUB" | ssh-keygen -lf - 2>/dev/null | awk '{ print $2 }')"
  if cm_key_is_authorized "$KEY_PUB"; then KEY_AUTHORIZED=true; fi
}

# One line on the key, for a person (cm_key_resolve first)
cm_key_summary() {
  local where
  case "$KEY_SOURCE" in
    none) echo "none: cm site key --generate makes $(anfs_display "$(cm_key_file)")"; return ;;
    env) where="CM_SSH_PRIVATE_KEY" ;;
    file) where="$(anfs_display "$KEY_FILE")" ;;
  esac
  if $KEY_AUTHORIZED; then
    echo "$KEY_FP from $where, in the site's ssh/authorized_keys ($(cm_key_count) keys)"
  else
    echo "$KEY_FP from $where, NOT in the site's ssh/authorized_keys: the tools would lock themselves out"
  fi
}

# Make the site's key file and add its public key to the site's authorized_keys. Never replaces
# a key (73).
cm_key_generate() {
  local file pub auth
  file="$(cm_key_file)" auth="$(cm_key_authorized_file)"
  [[ ! -e "$file" ]] || anfs_fail 73 "$(anfs_display "$file") exists; cm never replaces a key"
  anfs_require ssh-keygen "OpenSSH, which stack/ssh installs"
  mkdir -p "${file%/*}" && chmod 700 "${file%/*}" "${file%/*/*}"
  ssh-keygen -q -t ed25519 -N "" -C "cm@$SITE_NAME" -f "$file" || anfs_die "ssh-keygen could not make $(anfs_display "$file")"
  pub="$(cat "$file.pub")"
  mkdir -p "${auth%/*}"
  printf '%s\n' "$pub" >> "$auth"
  echo "Made $(anfs_display "$file") (ed25519, no passphrase) and added its public key to $(anfs_display "$auth"): commit that file." >&2
  echo "To keep the key in 1Password instead: store the private key there and have fnox set CM_SSH_PRIVATE_KEY from it; the file is then only a fallback, and may go." >&2
}

#!/usr/bin/env bash
# What vsm asks the backends, once per process, and what it makes of it: the accounts each type
# sees, each account's vaults, a vault's status, and fnox's providers.

declare -gA _VSM_SEEN=() _VSM_SEEN_OK=() _VSM_VL=() _VSM_VL_OK=() _VSM_PRIV=() _VSM_IT=() _VSM_IT_OK=()

# The accounts a type's backend sees (its plugin's `accounts`), TSV id url email remote, into
# REPLY; 1 when the plugin failed
vsm_seen_accounts() {
  local type="$1" out
  if [[ -z "${_VSM_SEEN_OK[$type]:-}" ]]; then
    if out=$(vsm_call "$type" accounts); then
      _VSM_SEEN[$type]=$out _VSM_SEEN_OK[$type]=0
    else
      _VSM_SEEN[$type]="" _VSM_SEEN_OK[$type]=1
    fi
  fi
  REPLY=${_VSM_SEEN[$type]}
  return "${_VSM_SEEN_OK[$type]}"
}

# An account's status, into REPLY: signed in, not signed in, no plugin, unreachable (the plugin
# could not list its accounts). Usage: vsm_account_status <index>
vsm_account_status() {
  local j="$1" type="${VSM_A_TYPE[$1]}" id line
  if ! vsm_has_type "$type"; then REPLY="no plugin"; return 0; fi
  if ! vsm_seen_accounts "$type"; then REPLY="unreachable"; return 0; fi
  while vsm_tsv id line; do
    [[ "$id" == "${VSM_A_ID[j]}" ]] && { REPLY="signed in"; return 0; }
  done <<< "$REPLY"
  REPLY="not signed in"
}

# An account's vaults (its plugin's `vault_list`), TSV name description, into REPLY; 1 when the
# plugin failed. Usage: vsm_account_vaults <index>
vsm_account_vaults() {
  local j="$1" out
  if [[ -z "${_VSM_VL_OK[$j]:-}" ]]; then
    if out=$(vsm_call "${VSM_A_TYPE[j]}" vault_list "${VSM_A_ID[j]}"); then
      _VSM_VL[$j]=$out _VSM_VL_OK[$j]=0
    else
      _VSM_VL[$j]="" _VSM_VL_OK[$j]=1
    fi
  fi
  REPLY=${_VSM_VL[$j]}
  return "${_VSM_VL_OK[$j]}"
}

# A vault's status, into REPLY, and its description in the backend into VSM_DESC:
#   ok, missing (not in the backend), unstamped (the stamp absent or different, where the type
#   stamps), unknown account (vaults.yml's account is not in accounts.yml, or none is implied),
#   no plugin (for the account's type), unreachable (the backend could not list the vaults)
# Usage: vsm_vault_status <vault index>
vsm_vault_status() {
  local v="$1" a="${VSM_V_ACC[$1]}" name desc
  VSM_DESC=""
  if (( a < 0 )); then REPLY="unknown account"; return 0; fi
  if ! vsm_has_type "${VSM_A_TYPE[a]}"; then REPLY="no plugin"; return 0; fi
  if ! vsm_account_vaults "$a"; then REPLY="unreachable"; return 0; fi
  while vsm_tsv name desc; do
    [[ -n "$name" && "$name" == "${VSM_V_NAME[v]}" ]] || continue
    VSM_DESC=$desc
    if vsm_can "${VSM_A_TYPE[a]}" vault_stamp; then
      vsm_stamp_of "$v"
      [[ "$desc" == "$REPLY" ]] || { REPLY="unstamped"; return 0; }
    fi
    REPLY="ok"
    return 0
  done <<< "$REPLY"
  REPLY="missing"
}

# The vaults working secrets must not be in, for an account (its plugin's `private_vaults`), one
# per line, into REPLY. Usage: vsm_private_vaults <account index>
vsm_private_vaults() {
  local j="$1"
  if [[ -z "${_VSM_PRIV[$j]+set}" ]]; then
    _VSM_PRIV[$j]=$(vsm_call "${VSM_A_TYPE[j]}" private_vaults "${VSM_A_ID[j]}" || true)
  fi
  REPLY=${_VSM_PRIV[$j]}
}

# A vault's items (its plugin's `item_list`, a JSON array), as TSV, one per line, into REPLY:
#   id title category updated fields (the labels, space-separated; a space in a label is _)
# 1 when the plugin failed or gave what is not such an array (said). The plugin never gives a
# value; none could reach this either: only those five keys are read.
# Usage: vsm_vault_items <vault index>
vsm_vault_items() {
  local v="$1" a="${VSM_V_ACC[$1]}" out
  if [[ -z "${_VSM_IT_OK[$v]:-}" ]]; then
    _VSM_IT[$v]="" _VSM_IT_OK[$v]=1
    if ! out=$(vsm_call "${VSM_A_TYPE[a]}" item_list "${VSM_A_ID[a]}" "${VSM_V_NAME[v]}"); then
      anfs_warn "vault ${VSM_V_NAME[v]}: the ${VSM_A_TYPE[a]} plugin could not list its items"
    elif ! out=$(yq -p json -o yaml -r '.[] | [(.id // "" | tostring), (.title // "" | tostring),
        (.category // "" | tostring), (.updated // "" | tostring),
        ((.fields // []) | map(tostring | sub("\s+"; "_")) | join(" "))] | join("\t")' <<< "$out" 2>/dev/null); then
      anfs_warn "vault ${VSM_V_NAME[v]}: the ${VSM_A_TYPE[a]} plugin's item list is not a JSON array of items"
    else
      _VSM_IT[$v]=$out _VSM_IT_OK[$v]=0
    fi
  fi
  REPLY=${_VSM_IT[$v]}
  return "${_VSM_IT_OK[$v]}"
}

# --- fnox's providers (decision 6) ----------------------------------------------------------------
# One [providers.<account>] per account, from its plugin's `provider` lines, in a file anfs/fnox
# imports: $XDG_STATE_HOME/fnox/imports.d/vsm.toml. Generated state: vsm init writes it, and
# `vsm config set|unset` of a cache setting; vsm validate installed says when it is not what
# accounts.yml and the settings give.
#
# fnox's daemon cache (fnox 1.52): a value stays cached until the daemon exits ([daemon]
# idle_timeout, anfs/fnox's config.toml) unless a TTL is set. cache_ttl is sliding (each read
# restarts it), max_cache_ttl absolute (from when the value was stored). An account's cache_ttl: /
# max_cache_ttl: in accounts.yml beats the machine's VSM_CACHE_TTL / VSM_MAX_CACHE_TTL; none is
# no limit.

vsm_providers_file() { REPLY="$XDG_STATE_HOME/fnox/imports.d/vsm.toml"; }

# A cache setting's value, checked, into REPLY (empty: none). Stops on one fnox would refuse: it
# would fail every fnox command that loads the file. Usage: _vsm_ttl_setting <NAME>
_vsm_ttl_setting() {
  REPLY=${!1:-}
  [[ -n "$REPLY" && "$REPLY" != none ]] || { REPLY=""; return 0; }
  vsm_duration_ok "$REPLY" || anfs_die "$1 '$REPLY': $VSM_DURATION_HELP (vsm config set $1=8h)"
}

# What the file should hold, on stdout (nothing: no account)
vsm_providers_render() {
  local j lines ttl max dttl dmax
  local -A seen=()
  (( ${#VSM_A_NAME[@]} )) || return 0
  # A vault's provider is never named as an account's
  for (( j = 0; j < ${#VSM_A_NAME[@]}; j++ )); do
    vsm_can "${VSM_A_TYPE[j]}" vault_provider || seen[${VSM_A_NAME[j]}]=1
  done
  _vsm_ttl_setting VSM_CACHE_TTL; dttl=$REPLY
  _vsm_ttl_setting VSM_MAX_CACHE_TTL; dmax=$REPLY
  printf '# Generated by vsm from ~/.config/vsm/accounts.yml and VSM_CACHE_TTL, VSM_MAX_CACHE_TTL: do not\n'
  printf '# edit (vsm init writes it again).\n'
  printf "# fnox's providers, one per account; a secret names its account: provider = \"<account>\".\n"
  for (( j = 0; j < ${#VSM_A_NAME[@]}; j++ )); do
    if ! vsm_has_type "${VSM_A_TYPE[j]}"; then
      printf '\n# %s: no plugin for type %s, so no provider\n' "${VSM_A_NAME[j]}" "${VSM_A_TYPE[j]}"
      continue
    fi
    # The account's own, else the machine's; none: no limit
    ttl=${VSM_A_TTL[j]:-$dttl} max=${VSM_A_MAXTTL[j]:-$dmax}
    [[ "$ttl" != none ]] || ttl=""
    [[ "$max" != none ]] || max=""
    if vsm_can "${VSM_A_TYPE[j]}" vault_provider; then
      _vsm_vault_providers "$j" "$ttl" "$max"
      continue
    fi
    lines=$(vsm_call "${VSM_A_TYPE[j]}" provider "${VSM_A_ID[j]}" "$ttl" "$max") ||
      anfs_die "the ${VSM_A_TYPE[j]} plugin gave no provider for account ${VSM_A_NAME[j]}"
    printf '\n[providers.%s]\n%s\n' "${VSM_A_NAME[j]}" "$lines"
  done
}

# A type with vault_provider (decided in vsm/05: fnox's bitwarden reference names no vault): one
# provider per declared vault of account <j>, [providers.<account>-<vault>], from the plugin's
# `provider <id> <ttl> <max> <vault> <key=value>...` (the vault's own keys from vaults.yml). A
# vault the plugin gives none for (its keys missing), or whose name another provider has, is a
# comment. Usage: _vsm_vault_providers <account index> <ttl> <max>  (in vsm_providers_render)
_vsm_vault_providers() {
  local j="$1" ttl="$2" max="$3" v n=0 name lines
  [[ -n "${_VSM_VAULTS_READ:-}" ]] || vsm_vaults_read
  for (( v = 0; v < ${#VSM_V_NAME[@]}; v++ )); do
    [[ "${VSM_V_ACC[v]}" == "$j" ]] || continue
    n=$((n + 1))
    vsm_vault_provider "$v"; name=$REPLY
    if [[ -n "${seen[$name]:-}" ]]; then
      printf '\n# %s: vault %s of %s has no provider: another provider is named %s\n' "$name" "${VSM_V_NAME[v]}" "${VSM_A_NAME[j]}" "$name"
      continue
    fi
    vsm_vault_keys "$v"
    if ! lines=$(vsm_call "${VSM_A_TYPE[j]}" provider "${VSM_A_ID[j]}" "$ttl" "$max" "${VSM_V_NAME[v]}" ${VSM_V_KEYS[@]+"${VSM_V_KEYS[@]}"} 2>/dev/null); then
      printf '\n# %s: vault %s of %s has no provider: its %s keys are not in vaults.yml (vsm vault record %s)\n' \
        "$name" "${VSM_V_NAME[v]}" "${VSM_A_NAME[j]}" "${VSM_A_TYPE[j]}" "${VSM_V_NAME[v]}"
      continue
    fi
    seen[$name]=1
    printf '\n[providers.%s]\n%s\n' "$name" "$lines"
  done
  (( n )) || printf '\n# %s: a provider per vault (type %s), and vaults.yml declares none of its vaults\n' "${VSM_A_NAME[j]}" "${VSM_A_TYPE[j]}"
}

# The file's state, into REPLY: current, stale, missing (no accounts and no file: current)
vsm_providers_state() {
  local file want
  vsm_providers_file; file=$REPLY
  want=$(vsm_providers_render)
  if [[ -z "$want" ]]; then
    [[ -e "$file" ]] && REPLY=stale || REPLY=current
  elif [[ ! -f "$file" ]]; then
    REPLY=missing
  elif [[ "$(< "$file")" == "$want" ]]; then
    REPLY=current
  else
    REPLY=stale
  fi
}

# Write the file when it differs (remove it when there is no account); REPLY: written, removed,
# current
vsm_providers_write() {
  local file want
  vsm_providers_file; file=$REPLY
  want=$(vsm_providers_render)
  if [[ -z "$want" ]]; then
    if [[ -e "$file" ]]; then rm -f "$file"; REPLY=removed; else REPLY=current; fi
    return 0
  fi
  if [[ -f "$file" && "$(< "$file")" == "$want" ]]; then REPLY=current; return 0; fi
  mkdir -p "${file%/*}"
  printf '%s\n' "$want" > "$file.$$" && mv -f "$file.$$" "$file" ||
    anfs_die "could not write $(anfs_display "$file")"
  REPLY=written
}

# Any command (not only init and config set; not validate, which only reads): when the providers
# file is not what accounts.yml and the settings give (missing, or stale: accounts.yml edited by
# hand or pulled), write it again and say so once, on stderr (a list's output stays the list). No
# secret is touched: the file holds providers only. Left alone, for vsm validate installed to
# report: no ~/.config/vsm/accounts.yml (it is not linked yet: writing would drop every provider),
# no account, an account whose type has no plugin here (writing would drop its provider), a plugin
# or a setting that fails, and -n.
# Usage: vsm_providers_refresh (after vsm_plugins_load and vsm_accounts_read)
vsm_providers_refresh() {
  local file want j state=stale
  [[ -e "$VSM_CONFIG_HOME/accounts.yml" ]] && (( ${#VSM_A_NAME[@]} )) || return 0
  for (( j = 0; j < ${#VSM_A_NAME[@]}; j++ )); do vsm_has_type "${VSM_A_TYPE[j]}" || return 0; done
  vsm_providers_file; file=$REPLY
  want=$(vsm_providers_render 2>/dev/null) && [[ -n "$want" ]] || return 0
  if [[ -f "$file" ]]; then
    [[ "$(< "$file")" != "$want" ]] || return 0
  else
    state=missing
  fi
  if ${CLI_OPT[dry-run]:-false}; then
    anfs_info "fnox's providers, $(anfs_display "$file"), are $state (-n: not written)" >&2
    return 0
  fi
  mkdir -p "${file%/*}"
  if ! { printf '%s\n' "$want" > "$file.$$" && mv -f "$file.$$" "$file"; }; then
    rm -f "$file.$$"
    anfs_warn "could not write $(anfs_display "$file") (fnox's providers, $state)"
    return 0
  fi
  anfs_info "Wrote $(anfs_display "$file"): fnox's providers were $state, not what accounts.yml and the cache settings give (no secret touched)" >&2
}

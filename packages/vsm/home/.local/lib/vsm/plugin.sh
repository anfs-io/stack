#!/usr/bin/env bash
# vsm's plugins: one per backend type (1password, bitwarden, keepass, ...).
#
# A backend's package ships ~/.local/lib/vsm.d/<package>/<type>.sh, linked as one directory
# (links: [.local/lib/vsm.d/<package>/]). vsm sources every vsm.d/*/*.sh, by package, then file
# (anfs_lib_ext, as ppm sources ppm.d). A plugin calls `vsm_plugin <type>` as it loads and
# defines vsm_<t>_<op> for each operation, <t> being the type with every character that is not
# a letter or a digit turned into _ (1password: vsm_1password_accounts). The README has the
# contract.

# The operations every plugin defines. A capability's operation is required when the plugin's
# capabilities say it (VSM_PLUGIN_CAPS_OPS, <capability>:<operation>: vault_stamp, item_move, and
# vault_provider's vault_record); vault_keys is optional (the type's own keys in vaults.yml)
VSM_PLUGIN_REQUIRED="capabilities accounts account_info vault_list vault_create private_vaults ref_vault ref_parse ref item_list item_create provider"
VSM_PLUGIN_CAPS_OPS="vault_stamp:vault_stamp item_move:item_move vault_provider:vault_record"

declare -gA VSM_PLUGIN_FILE=() VSM_PLUGIN_FN=() VSM_PLUGIN_CAPS=()
VSM_TYPES=()
VSM_PLUGIN_ERRORS=()
_VSM_LOADING=""
_VSM_PLUGINS_LOADED=""

# The function prefix of a type, into REPLY: 1password -> vsm_1password_
vsm_fn_prefix() {
  REPLY="vsm_${1//[^A-Za-z0-9]/_}_"
}

# Called by a plugin as it loads. Errors are collected; vsm_plugins_load reports them all.
# Usage: vsm_plugin <type>
vsm_plugin() {
  local type="${1:-}" other
  if [[ ! "$type" =~ ^[a-z0-9][a-z0-9._-]*$ ]]; then
    VSM_PLUGIN_ERRORS+=("$_VSM_LOADING: '$type' is not a plugin type (lower case letters, digits, . _ -)")
    return 0
  fi
  if [[ -n "${VSM_PLUGIN_FILE[$type]:-}" ]]; then
    VSM_PLUGIN_ERRORS+=("$_VSM_LOADING: type $type is already registered by ${VSM_PLUGIN_FILE[$type]}")
    return 0
  fi
  vsm_fn_prefix "$type"
  for other in "${VSM_TYPES[@]}"; do
    if [[ "${VSM_PLUGIN_FN[$other]}" == "$REPLY" ]]; then
      VSM_PLUGIN_ERRORS+=("$_VSM_LOADING: type $type has the functions of type $other (${VSM_PLUGIN_FILE[$other]}): ${REPLY}*")
      return 0
    fi
  done
  VSM_PLUGIN_FILE[$type]="$_VSM_LOADING"
  VSM_PLUGIN_FN[$type]="$REPLY"
  VSM_TYPES+=("$type")
}

# Source every plugin, once, and check each type defines what it must. Any error stops vsm,
# every one said, each naming its file.
vsm_plugins_load() {
  [[ -z "$_VSM_PLUGINS_LOADED" ]] || return 0
  _VSM_PLUGINS_LOADED=1
  local dir file type op fn before i
  local -a dirs=()
  mapfile -t dirs < <(anfs_lib_ext vsm)
  for dir in "${dirs[@]}"; do
    for file in "$dir"/*.sh; do
      [[ -f "$file" ]] || continue
      before=${#VSM_TYPES[@]}
      _VSM_LOADING=$(anfs_display "$file")
      # shellcheck source=/dev/null
      source "$file" || VSM_PLUGIN_ERRORS+=("$_VSM_LOADING: failed to load")
      for (( i = before; i < ${#VSM_TYPES[@]}; i++ )); do
        type=${VSM_TYPES[$i]}
        fn=${VSM_PLUGIN_FN[$type]}
        for op in $VSM_PLUGIN_REQUIRED; do
          declare -F "$fn$op" >/dev/null ||
            VSM_PLUGIN_ERRORS+=("$_VSM_LOADING: type $type does not define $fn$op")
        done
        if declare -F "${fn}capabilities" >/dev/null; then
          VSM_PLUGIN_CAPS[$type]=" $("${fn}capabilities" | tr '\n' ' ') "
          local cap
          for cap in $VSM_PLUGIN_CAPS_OPS; do
            op=${cap#*:} cap=${cap%%:*}
            if [[ "${VSM_PLUGIN_CAPS[$type]}" == *" $cap "* ]] && ! declare -F "$fn$op" >/dev/null; then
              VSM_PLUGIN_ERRORS+=("$_VSM_LOADING: type $type says $cap and does not define $fn$op")
            fi
          done
        fi
      done
    done
  done
  _VSM_LOADING=""
  if (( ${#VSM_PLUGIN_ERRORS[@]} )); then
    for i in "${VSM_PLUGIN_ERRORS[@]}"; do anfs_warn "plugin $i"; done
    anfs_fail 1 "fix or remove the plugin; nothing done"
  fi
}

# True when a plugin for the type is loaded
vsm_has_type() {
  [[ -n "${VSM_PLUGIN_FN[${1:-}]:-}" ]]
}

# What to say when no plugin is loaded for a type, into REPLY: "no plugin for type <type>", then
# the package to install when a source has one declaring that backend (meta.vsm.backend), as ppm
# lists it: "ppm install stack/1password". Without ppm or a package, the plain words.
# Usage: vsm_no_plugin <type>
vsm_no_plugin() {
  local pkg=""
  if command -v ppm >/dev/null 2>&1; then
    pkg=$(ppm list --all --meta vsm.backend "--value=$1" --columns=package 2>/dev/null </dev/null | head -n 1) || pkg=""
  fi
  if [[ -n "$pkg" ]]; then
    REPLY="no plugin for type $1: ppm install $pkg"
  else
    REPLY="no plugin for type $1 (its backend's package ships one)"
  fi
}

# True when the type says it can do <capability> natively
# Usage: vsm_can <type> <capability>
vsm_can() {
  [[ "${VSM_PLUGIN_CAPS[$1]:-}" == *" $2 "* ]]
}

# Run a plugin's operation for a type: its output and status, as the plugin gives them. An item_*
# operation runs untraced (--trace): an item's value may pass through the plugin's variables.
# Usage: vsm_call <type> <op> [args...]
vsm_call() {
  local type="$1" op="$2" _vsm_rc=0 _vsm_xt=false
  shift 2
  if ! vsm_has_type "$type"; then vsm_no_plugin "$type"; anfs_fail 69 "$REPLY"; fi
  if [[ "$op" == item_* && $- == *x* ]]; then _vsm_xt=true; { set +x; } 2>/dev/null; fi
  "${VSM_PLUGIN_FN[$type]}$op" "$@" || _vsm_rc=$?
  ! $_vsm_xt || set -x
  return "$_vsm_rc"
}

# True when the type defines an optional operation
vsm_defines() {
  vsm_has_type "$1" && declare -F "${VSM_PLUGIN_FN[$1]}$2" >/dev/null
}

# Read one line of TSV from stdin into the variables named, keeping empty fields (a tab is
# whitespace to `read`, which folds two of them into one)
# Usage: vsm_tsv <var>...
vsm_tsv() {
  local _vsm_l
  IFS= read -r _vsm_l || [[ -n "$_vsm_l" ]] || return 1
  _vsm_l=${_vsm_l//$'\t'/$'\x1f'}
  IFS=$'\x1f' read -r "$@" <<< "$_vsm_l"
}

#!/usr/bin/env bash
# pim: OpenTofu, pinned and run through mise (core installs it), as cim runs it: nothing is
# installed by hand, nothing global is set. Providers are kept in PIM_CACHE_HOME/plugins
# (TF_PLUGIN_CACHE_DIR, unless the environment sets it).
#
#   pim_tofu_words              the command into TOFU (an array)
#   pim_tofu <dir> <log> <arg>...   tofu -chdir=<dir> <arg>..., its output appended to <log>
#                                   (masked: PIM_ENV's values), PIM_ENV exported to it alone;
#                                   tofu's status. On failure, its last lines into PIM_TAIL

# The OpenTofu pim runs (cim's pin)
PIM_PIN_TOFU=1.13.9

pim_tofu_words() {
  [[ ${#TOFU[@]} -eq 0 ]] || return 0
  if [[ -n "${PIM_TOFU:-}" ]]; then
    read -r -a TOFU <<< "$PIM_TOFU"
    return 0
  fi
  anfs_require mise "https://mise.jdx.dev, which core installs"
  TOFU=(mise x "opentofu@$PIM_PIN_TOFU" -- tofu)
}
TOFU=()

pim_tofu() {
  local dir="$1" log="$2" rc=0
  shift 2
  pim_tofu_words
  mkdir -p "${log%/*}"
  printf '\n$ tofu %s  # %s\n' "$*" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$log"
  (
    local e
    for e in ${PIM_ENV[@]+"${PIM_ENV[@]}"}; do export "${e%%=*}=${e#*=}"; done
    export TF_IN_AUTOMATION=1 TF_INPUT=0
    export TF_PLUGIN_CACHE_DIR="${TF_PLUGIN_CACHE_DIR:-$PIM_CACHE_HOME/plugins}"
    mkdir -p "$TF_PLUGIN_CACHE_DIR"
    local -a names=()
    mapfile -t names < <(pim_env_names)
    local sub="$1"
    shift
    if [[ ${#names[@]} -gt 0 ]]; then
      anfs_run_masked "${names[@]}" -- "${TOFU[@]}" -chdir="$dir" "$sub" -no-color "$@" >> "$log" 2>&1
    else
      "${TOFU[@]}" -chdir="$dir" "$sub" -no-color "$@" >> "$log" 2>&1
    fi
  ) || rc=$?
  PIM_TAIL=""
  (( rc == 0 )) || PIM_TAIL=$(grep -v '^[[:space:]]*$' "$log" | tail -n 8)
  return "$rc"
}

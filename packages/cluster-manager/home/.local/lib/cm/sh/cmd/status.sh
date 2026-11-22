# cm's command: status. The site at a glance: the key, the agent, then each layer installed
# (cm_layers), as its own `<tool> status --json --site <site>` says (cm.sh's header has the
# shape), and the one next thing across them all: the site's own steps first (the key, the
# agent), then the lowest-order layer's next. Sourced by bin/cm only (not cm.sh); functions only.

# The site's own next step (cm_key_resolve and cm_agent_state first, the state in $1), into
# STEP_NEXT and STEP_CMD; both "" when there is none
cm_status_site_step() {
  STEP_NEXT="" STEP_CMD=""
  if [[ "$KEY_SOURCE" == none ]]; then STEP_NEXT="cm site key --generate (the site has no key)" STEP_CMD="cm site key --generate"
  elif ! $KEY_AUTHORIZED; then STEP_NEXT="add the key's public half to the site's ssh/authorized_keys (cm site key)" STEP_CMD=""
  elif [[ "$1" == empty ]]; then STEP_NEXT="cm site agent (its key's lifetime ran out)" STEP_CMD="cm site agent"
  elif [[ "$1" != running ]]; then STEP_NEXT="cm site agent (the site key in memory)" STEP_CMD="cm site agent"
  fi
}

# One layer's status, into L_STATUS (ok, failed, missing), L_SUMMARY, L_COUNTS (JSON), L_NEXT,
# L_CMD, L_ERROR
cm_status_layer() {
  local tool="$1" out errf rc=0
  L_STATUS=ok L_SUMMARY="" L_COUNTS="{}" L_NEXT="" L_CMD="" L_ERROR=""
  if ! command -v "$tool" >/dev/null 2>&1; then
    L_STATUS=missing L_ERROR="$tool is registered (~/.local/lib/cm.d) but not on PATH"
    return 0
  fi
  errf="$(mktemp)"
  out="$("$tool" status --json --site "$SITE_NAME" </dev/null 2>"$errf")" || rc=$?
  if (( rc != 0 )); then
    L_STATUS=failed
    L_ERROR="$(grep -v '^[[:space:]]*$' "$errf" | head -1)"
    [[ -n "$L_ERROR" ]] || L_ERROR="$tool status exited $rc"
    rm -f "$errf"
    return 0
  fi
  rm -f "$errf"
  if ! L_COUNTS="$(yq -p json -o json -I0 '.counts // {}' <<< "$out" 2>/dev/null)" || [[ -z "$L_COUNTS" ]]; then
    L_STATUS=failed L_COUNTS="{}" L_ERROR="$tool status --json is not JSON"
    return 0
  fi
  L_SUMMARY="$(yq -p json -r '.summary // ""' <<< "$out")"
  L_NEXT="$(yq -p json -r '.next // ""' <<< "$out")"
  L_CMD="$(yq -p json -r '.next_command // ""' <<< "$out")"
  if [[ -z "$L_SUMMARY" ]]; then
    L_SUMMARY="$(yq -p json -r '.counts // {} | to_entries | map((.value | tostring) + " " + .key) | join(" · ")' <<< "$out")"
  fi
  [[ -n "$L_NEXT" || -z "$L_CMD" ]] || L_NEXT="$L_CMD"
}

cmd_status() {
  local name agent left=0 order tool title next="" next_cmd="" published layers_json="" n=0
  local -a rows=()
  cm_require_yq
  cm_site
  name="$(cm_conf .name)"
  cm_key_resolve
  cm_agent_state
  agent="$REPLY"
  [[ "$agent" != running ]] || left="$(cm_agent_left)"
  cm_status_site_step "$agent"
  next="$STEP_NEXT" next_cmd="$STEP_CMD"
  published="$(cm_hosts_published | grep -c . || true)"

  while read -r order tool title; do
    [[ -n "$tool" ]] || continue
    cm_status_layer "$tool"
    n=$((n + 1))
    if [[ -z "$next" && "$L_STATUS" == ok && -n "$L_NEXT" ]]; then next="$L_NEXT" next_cmd="$L_CMD"; fi
    rows+=("$title"$'\x1f'"$tool"$'\x1f'"$L_STATUS"$'\x1f'"$L_SUMMARY"$'\x1f'"$L_NEXT"$'\x1f'"$L_ERROR")
    layers_json+="${layers_json:+,}{\"order\":$(cm_json_str "$order"),\"tool\":$(cm_json_str "$tool"),\"title\":$(cm_json_str "$title")"
    layers_json+=",\"status\":$(cm_json_str "$L_STATUS"),\"summary\":$(cm_json_str "$L_SUMMARY"),\"counts\":$L_COUNTS"
    layers_json+=",\"next\":$(cm_json_str "$L_NEXT"),\"next_command\":$(cm_json_str "$L_CMD"),\"error\":$(cm_json_str "$L_ERROR")}"
  done < <(cm_layers)

  if [[ -z "$next" ]]; then
    if (( n == 0 )); then next="nothing here: no layer is installed (chm, stack/cluster-host-manager, manages the hosts)"
    else next="nothing: every layer is as far as it goes"
    fi
  fi

  if anfs_json_on; then
    printf '{"site":%s,"name":%s,"key_source":%s,"key":%s,"key_authorized":%s,"agent":%s,"agent_left":%s,"published_hosts":%s,"layers":[%s],"next":%s,"next_command":%s}\n' \
      "$(cm_json_str "$SITE_NAME")" "$(cm_json_str "$name")" "$(cm_json_str "$KEY_SOURCE")" "$(cm_json_str "$KEY_FP")" \
      "$(cm_json_str "$KEY_AUTHORIZED")" "$(cm_json_str "$agent")" "$(cm_json_str "$left")" "$(cm_json_str "$published")" \
      "$layers_json" "$(cm_json_str "$next")" "$(cm_json_str "$next_cmd")"
    return 0
  fi
  printf 'site %s%s\n\n' "$SITE_NAME" "${name:+ ($name)}"
  printf 'key    %s\n' "$(cm_key_summary)"
  printf 'agent  %s\n' "$(cm_agent_summary)"
  (( published == 0 )) || printf 'hosts the tools published: %s\n' "$published"
  printf '\n'
  if (( n == 0 )); then
    printf 'no layers installed: cm holds the site; chm (stack/cluster-host-manager) its hosts,\ncsm (stack/cluster-service-manager) its services\n'
  else
    local r st summary lnext err width=0
    for r in "${rows[@]}"; do title="${r%%$'\x1f'*}"; (( ${#title} <= width )) || width=${#title}; done
    for r in "${rows[@]}"; do
      IFS=$'\x1f' read -r title tool st summary lnext err <<< "$r"
      case "$st" in
        ok) printf '%-*s  %-4s %s\n' "$width" "$title" "$tool" "${summary:-nothing yet}"
            [[ -z "$lnext" ]] || printf '%-*s       next: %s\n' "$width" "" "$lnext" ;;
        *) printf '%-*s  %-4s %s: %s\n' "$width" "$title" "$tool" "$st" "$err" ;;
      esac
    done
  fi
  printf '\nnext: %s\n' "$next"
}

# vsm

# --- anfs onboard (the contract: anfs/ppm's lib/ppm/onboard.sh) ---------------------------------
#   backend   backends' packages, for vsm's plugins: the question's answers (package.yml,
#             installs: true; a multi) are installed by the walk before this runs; this only looks

# The backend types whose plugins are installed (~/.local/lib/vsm.d/<package>/<type>.sh), one per line
_vsm_onboard_types() {
  local f
  for f in "$HOME"/.local/lib/vsm.d/*/*.sh; do
    [[ -f "$f" ]] || continue
    f="${f##*/}"
    printf '%s\n' "${f%.sh}"
  done
}

onboard_backend_detect() {
  local types
  types=$(_vsm_onboard_types | paste -sd, - | sed 's/,/, /g')
  if [[ -z "$types" ]]; then
    # none: the person uses neither (the question's none: choice); the step is skipped
    if [[ "$(onboard_opt backend)" == none ]]; then
      onboard_state skip
      onboard_detail "none picked (--backend none)"
      return 0
    fi
    onboard_detail "no backend for vsm (--backend: ppm list --all --meta vsm.backend)"
    return 1
  fi
  onboard_set vsm_backends "$types"
  onboard_detail "$types (next: vsm init, your accounts)"
}

onboard_backend() {
  onboard_backend_detect
}

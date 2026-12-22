# pim.sh — pim's shell integration, in either shell: its completion (anfs/anfs's
# anfs_complete asks `pim __complete`, so nothing here goes stale)

anfs_complete pim

# `pim blueprint cd <blueprint>` and `pim target cd <target>`: through _anfs_cd (anfs/anfs's
# sh/10-lib/anfs.sh), which asks `pim <group> path`
command -v pim >/dev/null 2>&1 || return 0
pim() {
  if { [ "${1:-}" = blueprint ] || [ "${1:-}" = target ]; } && [ "${2:-}" = cd ]; then
    local _pim_group=$1
    shift 2
    _anfs_cd -s "$_pim_group" pim "" "$@"
  else
    command pim "$@"
  fi
}

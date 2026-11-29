# cim's command: setup, this machine's toolchain (setup.sh). Sourced by bin/cim only (not
# cim.sh); functions only.

cmd_setup() {
  local dry="${CLI_OPT[dry-run]:-false}"
  cim_require_yq
  cim_paths
  cim_setup_tools
  cim_setup_venv "$dry"
  cim_setup_collections "$dry"
  cim_setup_plugins "$dry"
  printf '%s' "$SETUP_ROWS" | anfs_table
  return "$SETUP_RC"
}

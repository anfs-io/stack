# cm's command: site key. Sourced by bin/cm only (not cm.sh); functions only.

cmd_site_key() {
  local generate="${CLI_OPT[generate]:-false}" dry="${CLI_OPT[dry-run]:-false}"
  cm_site "${1:-}"
  cm_key_resolve
  if [[ "$KEY_SOURCE" == none ]] && $generate; then
    if $dry; then
      anfs_json_on || anfs_info "Would make $(anfs_display "$(cm_key_file)") and add its public key to $(anfs_display "$(cm_key_authorized_file)")"
      anfs_result site "$SITE_NAME" source none file "$(cm_key_file)" key "" authorized false keys "$(cm_key_count)" action "would generate"
      return 0
    fi
    cm_key_generate
    cm_key_resolve
  fi
  if anfs_json_on; then
    anfs_result site "$SITE_NAME" source "$KEY_SOURCE" file "$KEY_FILE" key "$KEY_FP" authorized "$KEY_AUTHORIZED" keys "$(cm_key_count)"
  else
    anfs_info "$SITE_NAME: $(cm_key_summary)"
  fi
  [[ "$KEY_SOURCE" != none ]] || exit 1
  $KEY_AUTHORIZED || exit 1
}

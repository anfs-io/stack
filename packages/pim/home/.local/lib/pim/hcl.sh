#!/usr/bin/env bash
# pim: what an implementation's OpenTofu says, read from the HCL and never written twice
# (anfs-mnbg): `tofu show -json -module=<dir>`, which needs no init and no network.
#
#   pim_hcl <impl dir>          its JSON into PIM_HCL; 1 with PIM_ERR (tofu's first error line)
#   pim_hcl_providers           the local names of its required_providers, one per line
#   pim_hcl_provider_rows       "<name>\t<source>\t<version constraint>" per provider
#   pim_hcl_vars                "<name>\t<required>\t<sensitive>" per variable (required: true
#                               when it has no default)
#   pim_hcl_outputs             "<name>\t<sensitive>" per output
#   (each reads PIM_HCL)

pim_hcl() {
  local out
  PIM_HCL="" PIM_ERR=""
  pim_tofu_words
  if ! out=$("${TOFU[@]}" show -json -no-color "-module=$1" 2>&1); then
    PIM_ERR=$(printf '%s\n' "$out" | sed -E 's/\x1b\[[0-9;]*[A-Za-z]//g; s/^[│╷╵ ]*//' | grep -m1 -E '^Error' || true)
    [[ -n "$PIM_ERR" ]] || PIM_ERR="tofu could not read it"
    return 1
  fi
  PIM_HCL="$out"
}

pim_hcl_providers() { yq -p json -r '.provider_config // {} | keys | .[]' <<< "$PIM_HCL"; }

pim_hcl_provider_rows() {
  yq -p json -r '.provider_config // {} | to_entries[] |
    .key + "	" + ((.value.full_name // .key) | sub("^registry\.opentofu\.org/"; "")) + "	" + (.value.version_constraint // "")' <<< "$PIM_HCL"
}

pim_hcl_vars() {
  yq -p json -r '.root_module.variables // {} | to_entries[] |
    .key + "	" + ((.value.required // false) | tostring) + "	" + ((.value.sensitive // false) | tostring)' <<< "$PIM_HCL"
}

pim_hcl_outputs() {
  yq -p json -r '.root_module.outputs // {} | to_entries[] | .key + "	" + ((.value.sensitive // false) | tostring)' <<< "$PIM_HCL"
}

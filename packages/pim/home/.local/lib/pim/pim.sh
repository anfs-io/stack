#!/usr/bin/env bash
# pim's library: what the commands share. Sourced by ~/.local/bin/pim after anfs's paths.sh,
# log.sh, cli.sh, table.sh, detail.sh and config.sh, and anfs_tool_paths pim.
#
#   catalog.sh      the two kinds pim applies, blueprints/ and targets/, through core's catalog
#   hcl.sh          what an implementation's OpenTofu says: providers, variables, outputs
#   validate.sh     pim validate blueprint: each implementation against its contract
#   deployments.sh  the deployments, deployments/<name>.yml in the spaces' repositories (wsm)
#   credentials.sh  a target's credentials, resolved for the one tofu process (the seam)
#   tofu.sh         OpenTofu, pinned, through mise; a deployment's run folder and its log
#   plan.sh         pim plan and pim apply: the order, the root module, the tfvars, the record
#
# Functions only, prefixed pim_ (public) and _pim_ (internal); the bash floor (5.2).

for _pim_f in catalog hcl validate deployments credentials tofu plan; do
  # shellcheck source=/dev/null
  source "${BASH_SOURCE[0]%/*}/$_pim_f.sh"
done
unset _pim_f

# cim: the library (stack/cloud-infrastructure-manager). bin/cim sources it, and so does a tool
# built on cim's sites (ctm), after anfs's libraries (paths.sh, log.sh, cli.sh, table.sh):
#
#   CIM_LIB_DIR="${CIM_LIB_DIR:-$HOME/.local/lib/cim}"
#   [[ -f "$CIM_LIB_DIR/sh/cim.sh" ]] || { echo "ctm: stack/cloud-infrastructure-manager is not installed" >&2; exit 69; }
#   source "$CIM_LIB_DIR/sh/cim.sh"                     # sources the rest of lib/cim/sh/
#
# Functions only, each prefixed cim_, and a few constants: sourcing it runs nothing, reads no
# file and never declares a command (cim's commands are in sh/cmd/, which only bin/cim sources).
#
#   paths.sh     cim_paths: CIM_STATE_DIR CIM_DATA_DIR CIM_RUNTIME, the toolchain's paths, and
#                cim's settings (CIM_SITES_DIR, CIM_SITE, CIM_AGENT_LIFETIME, CIM_PYTHON,
#                CIM_UV_VERSION) from the environment, else cim.local.env, else cim.env
#   site.sh      cim_site (SITE_NAME SITE_DIR SITE_CONF SITE_INV SITE_CLUSTER SITE_NETWORK
#                SITE_SERVICES SITE_STATE SITE_DATA SITE_DISCOVERED SITE_LOGS, and SITE_FROM: why
#                this site), cim_site_dirs, cim_site_default, cim_site_say (a list's first
#                line); cim_yq, cim_yq_rows, cim_require_yq, cim_conf
#   key.sh       cim_key_resolve (KEY_SOURCE KEY_FILE KEY_PUB KEY_FP KEY_AUTHORIZED),
#                cim_key_require (none: 77), cim_key_generate (cim site new, cim site key --generate only)
#   agent.sh     cim_agent_paths, cim_agent_state, cim_agent_ensure, cim_agent_stop, ...
#   logs.sh      the run logs (logs/runs/) and each host's (logs/hosts/<host>.log)
#   layers.sh    the layers, the records (entries/<layer>/<name>.state), the names, the gate
#   hoststate.sh the devices' and hosts' STATUS and NEXT; devices.sh, discover.sh, hostsfile.sh,
#                host.sh, sshconfig.sh: the metal; ansible.sh: running a playbook
#   cluster.sh   the cluster entry; entries.sh, tofu.sh, play.sh: network and services entries,
#                kinds (an OpenTofu module's, a playbook's); telemetry.sh: the site's receiver,
#                which every play gets (cim_telemetry)
#   setup.sh     the toolchain; util.sh, ip.sh: small things, IPv4 arithmetic
#
# STATUS and NEXT, the conventions every list keeps: STATUS, one word or two for where a thing
# is; NEXT, the one command that takes it on, in full (`cim host apply kvm1`; its key next in
# --json), or `-`. A show adds why after it, in brackets (--json: reason).

# shellcheck disable=SC2034 # its globals are the library's and the commands' (cim.sh)
CIM_SITE_FILE=site.yml

# Where the library is: a tool sets CIM_LIB_DIR before sourcing; else this file's directory's parent
if [[ -z "${CIM_LIB_DIR:-}" ]]; then
  CIM_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fi

# The rest of the library, beside this file
_cim_d="$(dirname "${BASH_SOURCE[0]}")"
for _cim_f in paths site key agent util ip logs layers hoststate devices discover hostsfile host sshconfig ansible cluster entries tofu play telemetry mounts setup; do
  # shellcheck source=/dev/null
  source "$_cim_d/$_cim_f.sh"
done
unset _cim_d _cim_f

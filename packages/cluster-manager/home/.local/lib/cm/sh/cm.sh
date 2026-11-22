# cm: the library every cluster tool shares (stack/cluster-manager). cm, chm and csm source it,
# after anfs's libraries (paths.sh, log.sh, cli.sh, table.sh):
#
#   CM_LIB_DIR="${CM_LIB_DIR:-$HOME/.local/lib/cm}"     # a test points it at the checkout
#   [[ -f "$CM_LIB_DIR/sh/cm.sh" ]] || { echo "chm: stack/cluster-manager is not installed" >&2; exit 69; }
#   source "$CM_LIB_DIR/sh/cm.sh"                       # sources the rest of lib/cm/sh/
#
# Functions only, each prefixed cm_, and a few constants: sourcing it runs nothing, reads no file
# and never declares a command (cm's own commands are in sh/cmd/, which only bin/cm sources). A
# tool calls these functions and never reads cm's files itself. The names are a contract
# (backplane docs, cm-plan.md §3):
#
#   paths.sh    cm_paths: CM_STATE CM_DATA CM_RUNTIME, and cm's settings (CM_SITES_DIR, CM_SITE,
#               CM_AGENT_LIFETIME) from the environment, else cm.local.env, else cm.env
#   site.sh     cm_site [name] (SITE_NAME SITE_DIR SITE_CONF SITE_INV SITE_SERVICES SITE_STATE
#               SITE_DATA SITE_DISCOVERED), cm_site_dirs, cm_site_default, cm_tool_state <tool>,
#               cm_tool_data <tool>; cm_yq, cm_require_yq, cm_conf
#   key.sh      cm_key_resolve (KEY_SOURCE KEY_FILE KEY_PUB KEY_FP KEY_AUTHORIZED), cm_key_file,
#               cm_key_generate, cm_key_summary; the secret is CM_SSH_PRIVATE_KEY
#   agent.sh    cm_agent_paths (CM_AGENT_DIR CM_AGENT_RUN CM_AGENT_SOCK CM_AGENT_PID
#               CM_AGENT_LOADED CM_SITE_PUB), cm_agent_state, cm_agent_ensure, cm_agent_require,
#               cm_agent_stop, cm_agent_summary, cm_agent_left; CM_AGENT_LIFETIME
#   hosts.sh    cm_hosts_publish <tool> <file>, cm_hosts_published
#   layers.sh   cm_layers
#   util.sh     cm_age <file>, cm_json_str
#   ip.sh       IPv4 arithmetic for a site's networks: cm_cidr, cm_cidr_contains, ...
#
# STATUS and NEXT, the conventions every layer's lists keep:
#   - A list of a layer's resources (chm host ls, csm service ls) has STATUS, one word or two for
#     where the resource is (online, changed, failed, missing, ...), and NEXT, the one command
#     that takes it on, as a person types it without the tool's name (`update`, `adopt`), or `-`
#     when there is nothing to do or the tool does not manage it. Its --json has `next_command`,
#     the whole line (`chm host update kvm1`).
#   - The site's own steps come before any resource's: no key (cm site key --generate), a key the
#     site does not allow, no agent (cm site agent); then each layer, lowest CM_LAYER_ORDER first.
#
# A layer's status, `<tool> status --json [--site <site>]`, which cm status reads: one object,
#   {"tool": "chm", "title": "hosts", "site": "sg",
#    "summary": "4 online · 1 adopted",          one line for a person; "" for none
#    "counts": {"online": 4, "adopted": 1},       each STATUS and how many (numbers or strings)
#    "next": "chm host update kvm1 (its entry changed)",   the one next thing, as said; "" for nothing
#    "next_command": "chm host update kvm1"}      the command alone; "" when nothing, or not a command
# Exit 0 whatever the site's state; non-zero only when the status could not be had (cm status
# then shows the tool's first error line). Keys may be added; none renamed.
#
# A layer registers itself with ~/.local/lib/cm.d/<package>/layer, KEY=value lines (read, never
# sourced): CM_LAYER_TOOL=chm, CM_LAYER_ORDER=10, CM_LAYER_TITLE=hosts.

CM_SITE_FILE=cm.yml
CM_SERVICES_FILE=services.yml

# Where the library is: a tool sets CM_LIB_DIR before sourcing; else this file's directory's parent
if [[ -z "${CM_LIB_DIR:-}" ]]; then
  CM_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fi

# The rest of the library, beside this file
_cm_d="$(dirname "${BASH_SOURCE[0]}")"
for _cm_f in paths site key agent hosts layers util ip; do
  # shellcheck source=/dev/null
  source "$_cm_d/$_cm_f.sh"
done
unset _cm_d _cm_f

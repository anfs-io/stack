# node-exporter
#
# stack/node-exporter's hooks. post_install writes and loads node_exporter's service
# (lib/anfs/service.sh: io.anfs.node-exporter), listening on 127.0.0.1:9100 alone; the binary is
# brew's (package.yml), run from its stable link so a brew upgrade needs only a restart
# (ppm install stack/node-exporter again, or launchctl kickstart -k gui/$UID/io.anfs.node-exporter).
# post_remove unloads and deletes the service; its log stays (STATE).
#
# The libraries are sourced from this checkout (core/anfs's beside it, when there), not from
# ~/.local/lib: post_remove runs after the unstow.

NODE_EXPORTER_LISTEN=127.0.0.1:9100

_node_exporter_pkg() {
  local here core
  here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  core="$here/../../../core/packages/anfs/home/.local/lib/anfs"
  [[ -f "$core/service.sh" ]] || core="$HOME/.local/lib/anfs"
  # shellcheck source=/dev/null
  source "$core/paths.sh"
  # shellcheck source=/dev/null
  source "$core/service.sh"
  declare -gA NODE_EXPORTER_SVC=(
    [label]=io.anfs.node-exporter
    [unit]=anfs-node-exporter.service
    [desc]="node_exporter, this host's metrics on $NODE_EXPORTER_LISTEN"
    [by]=stack/node-exporter
    [log]="${XDG_STATE_HOME:-$HOME/.local/state}/node-exporter/node-exporter.log"
  )
}

post_install() {
  _node_exporter_pkg
  local bin
  bin=$(command -v node_exporter) || { ppm_fail "node_exporter is not on PATH (brew install node_exporter: package.yml's brew)"; return; }
  mkdir -p "${NODE_EXPORTER_SVC[log]%/*}"
  anfs_service_write NODE_EXPORTER_SVC "$bin" "--web.listen-address=$NODE_EXPORTER_LISTEN"
  anfs_service_load NODE_EXPORTER_SVC
  user_message "node_exporter on http://$NODE_EXPORTER_LISTEN/metrics; the local telemetry scrapes it with TELEMETRY_SCRAPE_HOST=true in ~/.config/pcm/containers/telemetry/local.env"
}

post_remove() {
  _node_exporter_pkg
  anfs_service_remove NODE_EXPORTER_SVC
}

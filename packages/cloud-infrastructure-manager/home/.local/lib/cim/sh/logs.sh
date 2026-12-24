# cim: the logs. Every run's whole output is a run log, $SITE_LOGS/runs/<stamp>-<action>.log
# (an Ansible play's, OpenTofu's, a kind's checks). Each host has a log of its own,
# $SITE_LOGS/hosts/<host>.log, its history: every Ansible run that touched it (cim_playbook
# splits the run log after the run, by the hosts its PLAY RECAP names), and a line for each
# step of its life that is not a play (device define, prepare, remove; a fresh record on
# enroll). A host's log is never removed, the host's removal included. Sourced by cim.sh;
# functions only.
#
# A host's log:
#
#   == 2026-11-28 14:03:12 · cim host apply node2 · run ~/.local/state/cim/sites/sg/logs/runs/<stamp>-apply-hosts-node2.log
#   TASK [bootstrap : The automation account]
#   ok: [node2]
#   TASK [...]
#   fatal: [node2]: FAILED! => {
#       ...
#   }
#   == failed · ok=3 changed=1 unreachable=0 failed=1 skipped=0 rescued=0 ignored=0
#   -- 2026-11-28 14:05:00 · cim device define node2 --install-disk ... · filled in: install_disk ...
#
# A run's section is its header (a plan's: "· plan, a check run (nothing changed) ·"), each
# task that has a result for the host and the host's result lines (a result's own lines with
# it: a {...} block, the indented ones, the [ERROR] block Ansible prints before a failure),
# then its result: passed or failed and the host's PLAY RECAP counts. A step is one -- line.

# A run log, in the site's runs: <stamp>-<name>.log, its path printed. A plan's in the site's
# cache (cim_scratch): a plan changes nothing in the state
# shellcheck disable=SC2034 # its globals are the library's and the commands' (cim.sh)
cim_log_new() {
  local d
  d="$(cim_scratch)/logs/runs"
  mkdir -p "$d"
  printf '%s\n' "$d/$(date +%Y%m%d-%H%M%S)-$1.log"
}

# A host's log
cim_host_log_file() {
  printf '%s\n' "$SITE_LOGS/hosts/$1.log"
}

# The command as it was typed, for a log's line (bin/cim sets CIM_COMMAND_LINE)
cim_log_command() {
  printf '%s\n' "${CIM_COMMAND_LINE:-${CLI_TOOL:-cim}}"
}

# A step of a host's life, one line in its log. Usage: cim_host_log_event <host> <what>
cim_host_log_event() {
  local f
  f="$(cim_host_log_file "$1")"
  mkdir -p "${f%/*}"
  printf -- '-- %s · %s · %s\n' "$(date '+%F %T')" "$(cim_log_command)" "$2" >> "$f"
}

# Each declared host a run's PLAY RECAP names gets the run's section in its log: what the run
# log says of it alone; a plan's run (CIM_PLANNING) none, its log is the plan's (in the cache).
# Usage: cim_host_logs_split <run log> <plan: true|false>
cim_host_logs_split() {
  local log="$1" plan="$2" host f recap kind=""
  ! ${CIM_PLANNING:-false} || return 0
  $plan && kind=" · plan, a check run (nothing changed)"
  while read -r host _; do
    cim_hosts_declared "$host" || continue
    f="$(cim_host_log_file "$host")"
    mkdir -p "${f%/*}"
    recap="$(awk -v h="$host" '/^PLAY RECAP/ { r = 1; next } r && $1 == h && $2 == ":" { $1 = ""; $2 = ""; sub(/^ +/, ""); print; exit }' "$log")"
    {
      printf '== %s · %s%s · run %s\n' "$(date '+%F %T')" "$(cim_log_command)" "$kind" "$(anfs_display "$log")"
      cim_host_log_lines "$host" "$log"
      if [[ "$recap" =~ unreachable=0( |$) && "$recap" =~ failed=0( |$) ]]; then
        printf '== passed · %s\n' "$recap"
      else
        printf '== failed · %s\n' "$recap"
      fi
    } >> "$f"
  done < <(cim_recap "$log")
}

# The lines of an Ansible run (its default callback's output, as cim's ansible.cfg sets it)
# that are <host>'s: each task header that has a result for it, then its results. A result line
# is "<state>: [<host>]..." (ok, changed, skipping, fatal, failed, unreachable, ...; "[<host> ->
# <delegate>]" too) or "included: <file> for <host>, ..."; its own lines follow it: through the
# closing } or ] when it ends with { or [, else those that are indented; "...ignoring" after an
# ignored failure. An [ERROR] block printed just before a host's failure is that host's.
# Usage: cim_host_log_lines <host> <run log>
cim_host_log_lines() {
  awk -v h="$1" '
    function is_result(line,   m) {
      # "<state>: [<host>...]" or "included: ... for a, b"
      if (match(line, /^[a-z]+: \[[^]]+\]/)) {
        m = substr(line, 1, RLENGTH)
        sub(/^[a-z]+: \[/, "", m); sub(/\]$/, "", m); sub(/ -> .*/, "", m)
        RHOST = m
        RSTATE = line; sub(/:.*/, "", RSTATE)
        return 1
      }
      if (line ~ /^included: .* for /) {
        RHOST = ""; RSTATE = "included"
        m = line; sub(/^included: .* for /, "", m)
        n = split(m, hs, /, */)
        for (i = 1; i <= n; i++) if (hs[i] == h) RHOST = h
        if (RHOST == "") RHOST = "\001"
        return 1
      }
      return 0
    }
    function emit(line) {
      if (!shown) { print task; shown = 1 }
      print line
    }
    # a result block being copied: through its closing brace, or its indented lines
    inblock == 2 { if (mine) print; if ($0 ~ /^[]}]$/) inblock = 0; next }
    inblock == 1 {
      if ($0 ~ /^[ \t]+[^ \t]/) { if (mine) print; next }
      inblock = 0
    }
    /^(TASK|RUNNING HANDLER) \[/ {
      task = $0; sub(/ \*+$/, "", task); shown = 0; nerr = 0; inerr = 0; lastmine = 0; next
    }
    /^\[ERROR\]: / { nerr = 0; inerr = 1 }
    /^\.\.\.ignoring$/ { if (lastmine) print; next }
    is_result($0) {
      inerr = 0
      mine = (RHOST == h); lastmine = mine && (RSTATE == "fatal" || RSTATE == "failed")
      if (mine) {
        if (RSTATE == "fatal" || RSTATE == "failed") {
          k = nerr; while (k > 0 && err[k] == "") k--
          for (i = 1; i <= k; i++) emit(err[i])
        }
        emit($0)
      }
      nerr = 0
      if ($0 ~ /[{[][ \t]*$/) inblock = 2; else inblock = 1
      next
    }
    inerr { err[++nerr] = $0; next }
  ' "$2"
}

# The start lines of a host log's run sections, one number per line
cim_host_log_starts() {
  grep -n '^== [0-9]\{4\}-' "$1" | cut -d: -f1 || true
}

# A host log's last failed run section, printed (nothing when none)
cim_host_log_last_failed() {
  awk '
    /^== [0-9][0-9][0-9][0-9]-/ { buf = $0 "\n"; open = 1; next }
    open && /^== (passed|failed) / { buf = buf $0 "\n"; if ($2 == "failed") last = buf; open = 0; next }
    open { buf = buf $0 "\n" }
    END { printf "%s", last }
  ' "$1"
}

# What a host's last failed run says: FAILED_TASKS (the tasks that failed on it, one per line,
# "TASK [...]") and FAILED_RUN (that run's log, as its header names it); "" when its log has no
# failed run. Usage: cim_host_log_failure <host>
cim_host_log_failure() {
  local f section
  FAILED_TASKS="" FAILED_RUN=""
  f="$(cim_host_log_file "$1")"
  [[ -f "$f" ]] || return 0
  section="$(cim_host_log_last_failed "$f")"
  [[ -n "$section" ]] || return 0
  FAILED_RUN="$(head -n1 <<< "$section" | sed -n 's/.* · run //p')"
  # a failure followed by ...ignoring is not one
  FAILED_TASKS="$(awk '
    function flush() { if (pend != "" && !seen[pend]++) print pend; pend = "" }
    /^(TASK|RUNNING HANDLER) \[/ { flush(); task = $0; next }
    /^(fatal|failed|unreachable): \[/ && task != "" { pend = task; next }
    /^\.\.\.ignoring$/ { pend = ""; next }
    END { flush() }
  ' <<< "$section")"
}

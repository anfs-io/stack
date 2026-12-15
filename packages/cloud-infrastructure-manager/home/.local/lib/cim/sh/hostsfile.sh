# cim: edits to a site's hosts.yml that leave the rest of it as the operator wrote it. yq -i
# would re-flow the whole file (blank lines dropped, aligned comments packed), and the file is
# hand-edited: so yq only finds the lines, and a short python3 step changes those lines alone.
# Every edit is read back with yq, and the file restored if it is not what was meant. Sourced by
# cim.sh; functions only.

# The line editor: argv <file> <op> ..., ops:
#   set <line> <value>              the value on that line (a "key: value  # comment" line); the
#                                   comment stays in its column
#   insert <line> <text>            text (lines) after that line
#   delete <first> <last>           those lines, and a blank line left before them
CIM_HOSTSFILE_PY='
import re, sys
path, op = sys.argv[1], sys.argv[2]
lines = open(path).read().split("\n")
if op == "set":
    n, value = int(sys.argv[3]), sys.argv[4]
    m = re.match(r"^(\s*[^:#]+:\s*)(\"[^\"]*\"|\x27[^\x27]*\x27|[^#\s][^#]*?)?(\s*)(#.*)?$", lines[n - 1])
    if not m:
        sys.exit("line %d is not a key: value line" % n)
    lead, old, gap, comment = m.group(1), m.group(2) or "", m.group(3), m.group(4)
    gap = " " * max(1, len(old) + len(gap) - len(value)) if comment else ""
    lines[n - 1] = (lead if lead.endswith(" ") else lead + " ") + value + gap + (comment or "")
elif op == "insert":
    n, text = int(sys.argv[3]), sys.argv[4]
    lines[n:n] = text.split("\n")
elif op == "delete":
    a, b = int(sys.argv[3]), int(sys.argv[4])
    if a > 1 and lines[a - 2].strip() == "":
        a -= 1
    del lines[a - 1:b]
else:
    sys.exit("unknown op " + op)
open(path, "w").write("\n".join(lines))
'

# A YAML scalar for hosts.yml: MACs double-quoted (YAML 1.1, which Ansible reads, takes some as
# base-60 numbers), an empty value as "", the rest as it is
cim_hosts_scalar() {
  if [[ -z "$1" || "$1" =~ ^[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}$ ]]; then
    printf '"%s"' "$1"
  else
    printf '%s' "$1"
  fi
}

# What to add to yq's `line` for hosts.yml's real line: yq (4.52) counts from after a file's
# leading comment block, so a file that starts with comments (the skeleton's does) is short by
# their lines. From where `all:` really is; 0 when it cannot tell
cim_hosts_line_offset() {
  local real said
  real="$(grep -n -m1 '^all:' "$1" | cut -d: -f1)"
  said="$(yq '.all | key | line' "$1" 2>/dev/null)"
  if [[ "$real" =~ ^[0-9]+$ && "$said" =~ ^[0-9]+$ ]] && (( said > 0 )); then echo $(( real - said ))
  else echo 0
  fi
}

# Restore the file and die when what yq reads back is not what was meant
_cim_hosts_check() {
  local hosts="$1" backup="$2" host="$3" key="$4" value="$5" got
  got="$(H="$host" K="$key" cim_yq '.all.hosts[strenv(H)][strenv(K)]' "$hosts" 2>/dev/null)" || got="<unreadable>"
  if [[ "$got" != "$value" ]]; then
    cp "$backup" "$hosts"
    rm -f "$backup"
    anfs_die "could not set $host's $key in $(anfs_display "$hosts") (read back: $got); left as it was"
  fi
}

# Set one key of a declared host: its line changed in place, or a line added at the end of the
# host's block. Usage: cim_hosts_set <host> <key> <value>
cim_hosts_set() {
  local host="$1" key="$2" value="$3" hosts="$SITE_INV/hosts.yml" n backup indent off
  backup="$(mktemp)"
  cp "$hosts" "$backup"
  off="$(cim_hosts_line_offset "$hosts")"
  n="$(H="$host" K="$key" yq '.all.hosts[strenv(H)][strenv(K)] | line' "$hosts")"
  if (( n > 0 )); then
    n=$(( n + off ))
    python3 -c "$CIM_HOSTSFILE_PY" "$hosts" set "$n" "$(cim_hosts_scalar "$value")" \
      || { cp "$backup" "$hosts"; rm -f "$backup"; anfs_die "could not edit $(anfs_display "$hosts") line $n"; }
  else
    n="$(( $(H="$host" yq '.all.hosts[strenv(H)] | key | line' "$hosts") + off ))"
    indent="$(sed -n "${n}p" "$hosts" | sed -E 's/^([[:space:]]*).*/\1/')  "
    n="$(( $(H="$host" yq '[.all.hosts[strenv(H)] | .. | line] | max' "$hosts") + off ))"
    python3 -c "$CIM_HOSTSFILE_PY" "$hosts" insert "$n" "$indent$key: $(cim_hosts_scalar "$value")"
  fi
  _cim_hosts_check "$hosts" "$backup" "$host" "$key" "$value"
  rm -f "$backup"
}

# Add a host: its block after the last host, a blank line before it, in the file's own
# indentation. Usage: cim_hosts_add <host> <key> <value> [<key> <value>...] (empty values left
# out). A file with no hosts yet (hosts: {}) is written by yq: there is nothing of the
# operator's to keep in it.
cim_hosts_add() {
  local host="$1" hosts="$SITE_INV/hosts.yml" n backup indent block k v off
  shift
  backup="$(mktemp)"
  cp "$hosts" "$backup"
  if [[ "$(yq '.all.hosts // {} | length' "$hosts")" == 0 ]]; then
    H="$host" yq -i '.all.hosts = {} | .all.hosts style="" | .all.hosts[strenv(H)] = {}' "$hosts"
    while (( $# >= 2 )); do
      k="$1" v="$2"
      shift 2
      [[ -n "$v" ]] || continue
      H="$host" K="$k" V="$v" yq -i '.all.hosts[strenv(H)][strenv(K)] = strenv(V)' "$hosts"
      [[ "$k" != mac_address ]] || H="$host" yq -i '.all.hosts[strenv(H)].mac_address style="double"' "$hosts"
    done
  else
    # shellcheck disable=SC2016 # yq's $k
    off="$(cim_hosts_line_offset "$hosts")"
    n="$(( $(yq '(.all.hosts | keys | .[0]) as $k | .all.hosts[$k] | key | line' "$hosts") + off ))"
    indent="$(sed -n "${n}p" "$hosts" | sed -E 's/^([[:space:]]*).*/\1/')"
    block=$'\n'"$indent$host:"
    while (( $# >= 2 )); do
      k="$1" v="$2"
      shift 2
      [[ -n "$v" ]] || continue
      block+=$'\n'"$indent  $k: $(cim_hosts_scalar "$v")"
    done
    n="$(( $(yq '[.all.hosts | .. | line] | max' "$hosts") + off ))"
    python3 -c "$CIM_HOSTSFILE_PY" "$hosts" insert "$n" "$block"
  fi
  H="$host" yq -e '.all.hosts | has(strenv(H))' "$hosts" >/dev/null 2>&1 \
    || { cp "$backup" "$hosts"; rm -f "$backup"; anfs_die "could not add $host to $(anfs_display "$hosts"); left as it was"; }
  rm -f "$backup"
}

# Take a host out: its block, the rest of the file as written. Usage: cim_hosts_remove <host>
cim_hosts_remove() {
  local host="$1" hosts="$SITE_INV/hosts.yml" first last backup off
  backup="$(mktemp)"
  cp "$hosts" "$backup"
  if [[ "$(yq '.all.hosts // {} | length' "$hosts")" == 1 ]]; then
    H="$host" yq -i 'del(.all.hosts[strenv(H)]) | .all.hosts style="flow"' "$hosts"
  else
    off="$(cim_hosts_line_offset "$hosts")"
    first="$(( $(H="$host" yq '.all.hosts[strenv(H)] | key | line' "$hosts") + off ))"
    last="$(( $(H="$host" yq '[.all.hosts[strenv(H)] | .. | line] | max' "$hosts") + off ))"
    python3 -c "$CIM_HOSTSFILE_PY" "$hosts" delete "$first" "$last"
  fi
  if cim_hosts_declared "$host" || ! yq '.' "$hosts" >/dev/null 2>&1; then
    cp "$backup" "$hosts"
    rm -f "$backup"
    anfs_die "could not take $host out of $(anfs_display "$hosts"); left as it was"
  fi
  rm -f "$backup"
}

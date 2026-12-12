#!/usr/bin/env bash
# The person's fnox values file and the secrets in it (`vsm secret`): where vsm writes, a
# secret's name and its per-command form, which commands get a name, and an entry added with the
# rest of the file left as it is.
#
# The values file is ~/.config/fnox/secrets.toml, shipped by the person's source's layer of
# stack/fnox: vsm writes <source>/packages/fnox/home/.config/fnox/secrets.toml, the checkout the
# person commits (anfs-dev units/secrets.md, decision 5). It holds [secrets] only, each
# `NAME = { provider = "<account>", value = "<reference>", env = "exec" }`.
#
# Which commands get a name: stack/fnox's $XDG_STATE_HOME/fnox/wraps, one `<command> <VAR>...`
# line per command the installed packages declare (meta.fnox.wrap). A command <cmd> reads <VAR>
# as <PREFIX>__<VAR> when a file declares that, else as <VAR>; the prefix is the command
# upper-cased, every other character `_`. The nearer scope wins first (a project's fnox.toml over
# the person's files), then the prefix within a scope: fnox.sh's _fnox_wrap_run, followed here.

VSM_VALUES_SUFFIX="packages/fnox/home/.config/fnox/secrets.toml"
# A variable a command reads (fnox's rule for meta.fnox.wrap: no __, the prefix's separator)
VSM_VAR_RE='^[A-Z_][A-Z0-9_]*$'
# A command fnox can wrap (it becomes a shell function)
VSM_CMD_RE='^[A-Za-z0-9_][A-Za-z0-9_.-]*$'

declare -gA VSM_WRAPS=()
VSM_WRAP_CMDS=()

# The values file in the source vsm writes (vsm_source first), into REPLY
vsm_values_file() { REPLY="$VSM_SRC_DIR/$VSM_VALUES_SUFFIX"; }

# A command's prefix, into REPLY: pi -> PI, claude-code -> CLAUDE_CODE
vsm_cmd_prefix() {
  REPLY=${1^^}
  REPLY=${REPLY//[^A-Z0-9]/_}
}

# Read the wraps file into VSM_WRAPS (<command> -> " VAR VAR ") and VSM_WRAP_CMDS (in its order).
# No file: none.
vsm_wraps_read() {
  local f="$XDG_STATE_HOME/fnox/wraps" cmd vars
  VSM_WRAPS=() VSM_WRAP_CMDS=()
  [[ -f "$f" ]] || return 0
  while IFS=' ' read -r cmd vars || [[ -n "$cmd" ]]; do
    [[ -n "$cmd" && "$cmd" != '#'* && -n "$vars" ]] || continue
    [[ -n "${VSM_WRAPS[$cmd]+set}" ]] || VSM_WRAP_CMDS+=("$cmd")
    VSM_WRAPS[$cmd]+=" $vars "
  done < "$f"
}

# The commands that read <VAR>, space-separated, into REPLY (empty: none)
vsm_wraps_reading() {
  local c out=""
  for c in ${VSM_WRAP_CMDS[@]+"${VSM_WRAP_CMDS[@]}"}; do
    [[ "${VSM_WRAPS[$c]}" != *" $1 "* ]] || out+="${out:+ }$c"
  done
  REPLY=$out
}

# The top-level secret names a fnox file declares, one per line (none when it cannot be read)
vsm_secret_names() {
  [[ -f "$1" ]] || return 0
  yq -p toml -o yaml -r '(.secrets // {}) | keys | .[]' "$1" 2>/dev/null || true
}

# A TOML basic string of <s>, into REPLY; 1 for a control character, which no reference has
vsm_toml_str() {
  local s="$1"
  [[ "$s" != *[[:cntrl:]]* ]] || return 1
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  REPLY="\"$s\""
}

# The values file's line for a secret, into REPLY. Usage: vsm_values_line <name> <account> <ref>
vsm_values_line() {
  local p r
  vsm_toml_str "$2" || return 1; p=$REPLY
  vsm_toml_str "$3" || return 1; r=$REPLY
  REPLY="$1 = { provider = $p, value = $r, env = \"exec\" }"
}

# <text> with <line> added to its [secrets] table, into REPLY: after the table's last entry
# (comments and blank lines after it, and the next table, stay where they are), or a [secrets]
# table appended when the file has none. Nothing else changes; the text ends with a newline.
# Usage: vsm_values_insert <text> <line>
vsm_values_insert() {
  local text="$1" add="$2" i h=-1 end last out=""
  local hdr='^[[:space:]]*\[[[:space:]]*secrets[[:space:]]*\][[:space:]]*(#.*)?$'
  local table='^[[:space:]]*\[' skip='^[[:space:]]*(#.*)?$'
  local -a L=()
  [[ -z "$text" ]] || mapfile -t L <<< "${text%$'\n'}"
  for (( i = 0; i < ${#L[@]}; i++ )); do
    [[ "${L[i]}" =~ $hdr ]] && { h=$i; break; }
  done
  if (( h < 0 )); then
    [[ -z "$text" ]] || out="${text%$'\n'}"$'\n\n'
    REPLY="$out[secrets]"$'\n'"$add"$'\n'
    return 0
  fi
  end=${#L[@]}
  for (( i = h + 1; i < ${#L[@]}; i++ )); do
    [[ "${L[i]}" =~ $table ]] && { end=$i; break; }
  done
  last=$h
  for (( i = h + 1; i < end; i++ )); do
    [[ "${L[i]}" =~ $skip ]] || last=$i
  done
  for (( i = 0; i <= last; i++ )); do out+="${L[i]}"$'\n'; done
  out+="$add"$'\n'
  for (( i = last + 1; i < ${#L[@]}; i++ )); do out+="${L[i]}"$'\n'; done
  REPLY=$out
}

# True when <new> (a file) is <old> (a file, or none) with secret <name> added as given, and
# nothing else changed: fnox reads it (when fnox is on PATH: yq takes TOML fnox refuses, a table
# defined twice), and yq finds the entry and the others unchanged. Says what is wrong, never with
# fnox's words (its error quotes the file's lines).
# Usage: vsm_values_check <old> <new> <name> <account> <ref>
vsm_values_check() {
  local old="$1" new="$2" got want empty rc=0
  if command -v fnox >/dev/null 2>&1; then
    empty=$(mktemp -d "${TMPDIR:-/tmp}/vsm-fnox.XXXXXX")
    (cd "$empty" && FNOX_CONFIG_DIR="$empty" fnox --no-color --config "$new" list >/dev/null 2>&1) || rc=$?
    rmdir "$empty" 2>/dev/null || true
    (( rc == 0 )) || { anfs_warn "the values file would not be TOML fnox reads"; return 1; }
  fi
  got=$(VSM_N=$3 yq -p toml -o json -I0 '.secrets[strenv(VSM_N)] | [.provider, .value, .env]' "$new" 2>&1) || {
    anfs_warn "the values file would not be TOML fnox reads: ${got##*: }"
    return 1
  }
  want=$(VSM_P=$4 VSM_R=$5 yq -n -o json -I0 '[strenv(VSM_P), strenv(VSM_R), "exec"]')
  [[ "$got" == "$want" ]] || { anfs_warn "the values file would not declare $3 as meant (fnox would read $got)"; return 1; }
  [[ -f "$old" ]] || return 0
  local a b
  a=$(yq -p toml -o json -I0 '[(.secrets // {}), del(.secrets)]' "$old" 2>/dev/null) || return 0
  b=$(VSM_N=$3 yq -p toml -o json -I0 '[(.secrets | del(.[strenv(VSM_N)])), del(.secrets)]' "$new" 2>/dev/null)
  [[ "$a" == "$b" ]] || { anfs_warn "adding $3 would change other entries of the values file"; return 1; }
}

# The file's scope rank, as fnox.sh's _fnox_wrap_declared ranks it, into REPLY: 0 for the
# person's files, else the length of the project directory's path plus one (nearer is higher;
# .config/fnox.toml counts as its parent). Usage: vsm_scope_rank <file> <scope>
vsm_scope_rank() {
  local d
  if [[ "$2" == person ]]; then REPLY=0; return 0; fi
  d=${1%/*}
  d=${d%/.config}
  REPLY=$(( ${#d} + 1 ))
}

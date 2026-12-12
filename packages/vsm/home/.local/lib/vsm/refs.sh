#!/usr/bin/env bash
# The fnox references to backend items: which secret, in which file, points at which vault, item
# and field. vsm reads a reference as the file writes it (its plugin's ref_parse) and never
# resolves it: no value is read, and a secret whose value is not a reference is dropped as it is
# read.
#
# The files:
#   the person's   every ~/.config/fnox/*.toml, $XDG_STATE_HOME/fnox/imports.d/*.toml, and what
#                  the generated config ($FNOX_CONFIG_DIR/config.toml, stack/fnox's) imports:
#                  every definition, also one another file's of the same name shadows
#   a directory's  (--dir) the project files fnox applies there: `fnox list --sources` run in it
#                  with an empty global config, so it names only the directory's fnox.toml (and
#                  .config/fnox.toml, fnox.local.toml), its parents', and what they import
#
# Left in arrays, one index per reference:
#   VSM_R_FILE   the file, as found (a link in ~/.config/fnox, or a project's path)
#   VSM_R_SHOWN  how it is shown: the name of a person's file (pi.toml), else the path (~/…)
#   VSM_R_SCOPE  person or project
#   VSM_R_NAME   the secret (profiles.<profile>.<NAME> for one in a profile)
#   VSM_R_PROV   its provider; VSM_R_REF the reference
#   VSM_R_TYPE VSM_R_VAULT VSM_R_ITEM VSM_R_REST   the plugin type and what its ref_parse gives
#   VSM_R_ACCS   the account indexes it may be in, space-separated: the one its provider names,
#                when that is an account of the type; else every account of the type
# and VSM_R_FILES, every file read, in order (the person's, then the directory's), each
# "<scope>\t<file>": what declares a name that is no reference (a plain value) is there too

VSM_R_FILE=() VSM_R_SHOWN=() VSM_R_SCOPE=() VSM_R_NAME=() VSM_R_PROV=() VSM_R_REF=()
VSM_R_TYPE=() VSM_R_VAULT=() VSM_R_ITEM=() VSM_R_REST=() VSM_R_ACCS=() VSM_R_FILES=()

# The person's fnox files, one path per line, each once
_vsm_fnox_person_files() {
  local cfg="$XDG_CONFIG_HOME/fnox" gen="${FNOX_CONFIG_DIR:-$XDG_STATE_HOME/fnox}/config.toml" f
  local -A seen=()
  {
    for f in "$cfg"/*.toml "$XDG_STATE_HOME/fnox/imports.d"/*.toml; do printf '%s\n' "$f"; done
    [[ ! -f "$gen" ]] || yq -p toml -o yaml -r '(.import // [])[]' "$gen" 2>/dev/null || true
  } | while IFS= read -r f; do
    [[ -f "$f" && -z "${seen[$f]:-}" ]] || continue
    seen[$f]=1
    printf '%s\n' "$f"
  done
}

# The project files fnox applies in <dir>, one path per line (none: no project config there)
_vsm_fnox_project_files() {
  local dir="$1" empty out rc=0
  empty=$(mktemp -d "${TMPDIR:-/tmp}/vsm-fnox.XXXXXX")
  out=$(cd "$dir" && FNOX_CONFIG_DIR="$empty" fnox --no-color list --sources 2>&1) || rc=$?
  rmdir "$empty" 2>/dev/null || true
  if (( rc )); then
    [[ "$out" == *"No configuration file found"* ]] ||
      anfs_warn "fnox could not list the secrets in $(anfs_display "$dir"): $(head -1 <<< "$out")"
    return 0
  fi
  # The Source File column, as stack/fnox's fnox.sh reads it (tests/scope.bats pins the format)
  awk 'NR == 1 { col = index($0, "Source File"); next }
    col {
      src = substr($0, col)
      if (match(src, /\.toml( |$)/)) { src = substr(src, 1, RSTART + 4); if (!(src in seen)) { seen[src] = 1; print src } }
    }' <<< "$out"
}

# How a file is shown, into REPLY
_vsm_ref_shown() {
  case "$1" in
    "$XDG_CONFIG_HOME/fnox/"*|"$XDG_STATE_HOME/fnox/imports.d/"*) REPLY=${1##*/} ;;
    *) REPLY=$(anfs_display "$1") ;;
  esac
}

# The references in one file. Usage: _vsm_refs_file <file> <scope>
_vsm_refs_file() {
  local file="$1" scope="$2" out name prov val t parsed vault item rest accs j shown
  # A secret's name, provider and value; a value with a tab or a newline is never a reference, and
  # is left out before vsm sees it
  out=$(yq -p toml -o yaml -r '
    ((.secrets // {}) | to_entries | .[] | select(.value | type == "!!map") |
      select((.value.value // "") | test("[\t\n\r]") | not) |
      [.key, (.value.provider // ""), (.value.value // "")] | join("\t")),
    ((.profiles // {}) | to_entries | .[] | .key as $p | (.value.secrets // {}) | to_entries | .[] |
      select(.value | type == "!!map") | select((.value.value // "") | test("[\t\n\r]") | not) |
      ["profiles." + $p + "." + .key, (.value.provider // ""), (.value.value // "")] | join("\t"))' "$file" 2>/dev/null) || {
    anfs_warn "$(anfs_display "$file") could not be read as TOML"
    return 0
  }
  _vsm_ref_shown "$file"; shown=$REPLY
  while vsm_tsv name prov val; do
    [[ -n "$name" && -n "$val" && "$name" != *. ]] || continue
    for t in "${VSM_TYPES[@]}"; do
      parsed=$(vsm_call "$t" ref_parse "$val" 2>/dev/null) || continue
      vsm_tsv vault item rest <<< "$parsed"
      [[ -n "$vault" && -n "$item" ]] || continue
      accs=""
      if vsm_account_index "$prov" && [[ "${VSM_A_TYPE[REPLY]}" == "$t" ]]; then
        accs=$REPLY
      else
        for (( j = 0; j < ${#VSM_A_NAME[@]}; j++ )); do
          [[ "${VSM_A_TYPE[j]}" != "$t" ]] || accs+="${accs:+ }$j"
        done
      fi
      VSM_R_FILE+=("$file") VSM_R_SHOWN+=("$shown") VSM_R_SCOPE+=("$scope") VSM_R_NAME+=("$name")
      VSM_R_PROV+=("$prov") VSM_R_REF+=("$val") VSM_R_TYPE+=("$t") VSM_R_VAULT+=("$vault")
      VSM_R_ITEM+=("$item") VSM_R_REST+=("$rest") VSM_R_ACCS+=("$accs")
      break
    done
  done <<< "$out"
}

# Read the references: the person's files, and <dir>'s project files when one is given (accounts
# and plugins first). Usage: vsm_refs_read [dir]
vsm_refs_read() {
  local dir="${1:-}" f
  VSM_R_FILE=() VSM_R_SHOWN=() VSM_R_SCOPE=() VSM_R_NAME=() VSM_R_PROV=() VSM_R_REF=()
  VSM_R_TYPE=() VSM_R_VAULT=() VSM_R_ITEM=() VSM_R_REST=() VSM_R_ACCS=() VSM_R_FILES=()
  local -a files=()
  mapfile -t files < <(_vsm_fnox_person_files)
  for f in ${files[@]+"${files[@]}"}; do VSM_R_FILES+=("person"$'\t'"$f"); _vsm_refs_file "$f" person; done
  [[ -n "$dir" ]] || return 0
  # Checked here: _vsm_fnox_project_files runs in a subshell, where stopping would not stop vsm
  [[ -d "$dir" ]] || cli_usage_err "--dir: $dir is not a directory"
  command -v fnox >/dev/null 2>&1 || anfs_fail 69 "--dir asks fnox which files apply there, and fnox is not on PATH (ppm install fnox)"
  local -A mine=()
  for f in ${files[@]+"${files[@]}"}; do mine[$f]=1; done
  mapfile -t files < <(_vsm_fnox_project_files "$dir")
  for f in ${files[@]+"${files[@]}"}; do
    [[ -n "$f" && -z "${mine[$f]:-}" ]] || continue
    VSM_R_FILES+=("project"$'\t'"$f")
    _vsm_refs_file "$f" project
  done
}

# True when reference <r> may be in account <a>'s vault <name>
# Usage: vsm_ref_in <r> <account index> <vault name>
vsm_ref_in() {
  [[ "${VSM_R_VAULT[$1]}" == "$3" && " ${VSM_R_ACCS[$1]} " == *" $2 "* ]]
}

# The file to rewrite for reference <r>, into REPLY: where its link leads, when that is in the
# source vsm writes (VSM_SRC_DIR, the person's checkout); 1 when vsm may not write it (a
# project's fnox.toml, another source's file, a file that is no link)
vsm_ref_writable() {
  local f="${VSM_R_FILE[$1]}"
  [[ -n "$VSM_SRC_DIR" && "${VSM_R_SCOPE[$1]}" == person && -L "$f" ]] || return 1
  _vsm_resolve "$f" || return 1
  [[ "$REPLY" == "$VSM_SRC_DIR/"* ]]
}

# Replace a reference in a file, as a TOML string ("<old>" or '<old>'), keeping everything else;
# REPLY: how many were replaced. Usage: vsm_ref_rewrite <file> <old> <new>
vsm_ref_rewrite() {
  local file="$1" old="$2" new="$3" text out n=0 q
  IFS= read -r -d '' text < "$file" || true
  out=$text
  for q in '"' "'"; do
    local s="$out" probe
    probe=${s//"$q$old$q"/}
    n=$(( n + (${#s} - ${#probe}) / (${#old} + 2) ))
    out=${s//"$q$old$q"/"$q$new$q"}
  done
  REPLY=$n
  (( n )) || return 0
  printf '%s' "$out" > "$file"
}

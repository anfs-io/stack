# fnox
#
# Keeps $XDG_STATE_HOME/fnox/wraps, the commands fnox.sh wraps at shell start, from every installed
# package's `meta.fnox.wrap` (AGENTS.md, "Declared wraps"):
#
#   meta:
#     fnox:
#       wrap:
#         pi: [ANTHROPIC_API_KEY, NVIDIA_API_KEY, OPENAI_API_KEY]
#
# fnox listens to ppm (lib/anfs/callbacks.sh): after every install or remove run it rebuilds the
# file from every installed package, so a package's declaration comes and goes with the package.
# The rebuild lives here, not in fnox.sh, so a shell start pays nothing for it. fnox itself is
# declared in .config/mise and installed by ppm.

# Installing fnox wraps what is installed already. The callback runs again at the end of this run,
# with every package it installed in place.
post_install() {
  anfs_callback_register ppm "$PPM_CURRENT_PACKAGE" fnox_ppm_changed
  fnox_wraps_build || ppm_fail "anfs/fnox could not write its wraps file (above)" || true
}

# ppm drops this package's registration itself. What this package wrote in $XDG_STATE_HOME/fnox
# goes with it: the wraps file, the generated config.toml (fnox.sh), the daemon's socket directory
# (fnox.sh points FNOX_DAEMON_SOCKET_DIR there; a daemon listening there is stopped first). What
# others write stays: imports.d/'s files are tools' (vsm's vsm.toml), anything else is fnox's own
# (its audit log); imports.d/ and the directory go only when empty.
post_remove() {
  local dir
  dir=$(_fnox_wraps_file) dir="${dir%/*}"
  [[ -d "$dir" ]] || return 0
  if [[ -d "$dir/daemon" ]]; then
    if command -v fnox >/dev/null 2>&1; then
      FNOX_CONFIG_DIR="$dir" FNOX_DAEMON_SOCKET_DIR="$dir/daemon" fnox daemon stop </dev/null >/dev/null 2>&1 || true
    fi
    rm -f "$dir"/daemon/*fnoxd.sock
    rmdir "$dir/daemon" 2>/dev/null || true
  fi
  rm -f "$dir/wraps" "$dir"/wraps.* "$dir/config.toml" "$dir"/config.toml.*
  rmdir "$dir/imports.d" 2>/dev/null || true
  rmdir "$dir" 2>/dev/null || true
}

# ppm calls this after every install/remove run: a full rebuild, which is always right
# Usage: fnox_ppm_changed <package.installed|package.removed> <repo/pkg>...
fnox_ppm_changed() {
  case "${1:-}" in
    package.installed | package.removed) fnox_wraps_build ;;
  esac
}

_fnox_wraps_file() { printf '%s/fnox/wraps\n' "${XDG_STATE_HOME:-$HOME/.local/state}"; }

_fnox_wraps_warn() {
  if declare -F anfs_warn >/dev/null; then anfs_warn "fnox: $*"; else echo "fnox: $*" >&2; fi
}

# Every installed layer's package.yml, into FNOX_METAS, and its <org>/<pkg> into FNOX_META_ID[<file>]:
# each tracker ppm keeps ($PPM_STATE_HOME/installed/<org>/<pkg>.yml) names one layer, found among
# its organisation's sources by the resolver ppm has loaded (lib/anfs/resolve.sh: anfs_sources;
# the first of them that has the package), so a package installed from two organisations
# (rjayroach/pi over anfs/pi) is read from both, and their declarations add up
declare -ga FNOX_METAS=()
declare -gA FNOX_META_ID=()
_fnox_wraps_metas() {
  local dir="${PPM_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}/ppm}/installed"
  local tracker org pkg i f
  FNOX_METAS=() FNOX_META_ID=()
  if ! declare -F anfs_sources >/dev/null; then
    _fnox_wraps_warn "the anfs resolver is not loaded (run by ppm): the wraps are not rebuilt"
    return 1
  fi
  anfs_sources packages
  for tracker in "$dir"/*/*.yml; do
    [[ -f "$tracker" ]] || continue
    org="${tracker%/*}" org="${org##*/}" pkg="${tracker##*/}" pkg="${pkg%.yml}"
    for i in "${!ANFS_SRC_NAMES[@]}"; do
      [[ "${ANFS_SRC_NAMES[$i]}" == "$org" ]] || continue
      f="${ANFS_SRC_KDIRS[$i]}/$pkg/package.yml"
      [[ -f "$f" ]] || continue
      FNOX_METAS+=("$f") FNOX_META_ID[$f]="$org/$pkg"
      break
    done
  done
}

# `<file> TAB c:<command> TAB v:<variable>` per declared variable (the prefixes keep an empty field
# a field: tabs run together in read), `v:?` for one that is not a string, and `<file> TAB ! TAB !`
# when meta.fnox.wrap is not a map
_FNOX_WRAPS_YQ='.meta.fnox.wrap | select(. != null) | (
  (select(tag != "!!map") | filename + "\t!\t!"),
  (select(tag == "!!map") | to_entries | .[] | (.key | tostring) as $k | .value |
    ((select(tag == "!!seq") | .[]), select(tag != "!!seq")) |
    filename + "\tc:" + $k + "\tv:" + (select(tag == "!!str") // "?")))'

# Rebuild the wraps file: every installed package's meta.fnox.wrap, merged per command, the
# variables sorted and unique. A bad command or variable is a warning naming the package, and is
# left out. Written whole (a temp file, then mv), so a shell starting meanwhile reads the old one.
fnox_wraps_build() {
  local file out meta one pkg cmd var warned=" "
  local -a metas=()
  file=$(_fnox_wraps_file)
  _fnox_wraps_metas || return 1
  metas=(${FNOX_METAS[@]+"${FNOX_METAS[@]}"})
  out=""
  if [[ ${#metas[@]} -gt 0 ]]; then
    # One yq for every file; a malformed one stops yq, so then one per file, naming those it can't read
    if ! out=$(yq -N -r "$_FNOX_WRAPS_YQ" "${metas[@]}" 2>/dev/null); then
      out=""
      for meta in "${metas[@]}"; do
        if one=$(yq -N -r "$_FNOX_WRAPS_YQ" "$meta" 2>/dev/null); then
          [[ -z "$one" ]] || out+="$one"$'\n'
        else
          _fnox_wraps_warn "skipping $meta: yq cannot read it"
        fi
      done
    fi
  fi
  mkdir -p "${file%/*}" || return 1
  {
    echo "# generated by anfs/fnox from installed packages' meta.fnox.wrap; do not edit"
    while IFS=$'\t' read -r meta cmd var; do
      [[ -n "$meta" ]] || continue
      pkg="${FNOX_META_ID[$meta]:-$meta}"
      if [[ "$cmd" == "!" ]]; then
        _fnox_wraps_warn "$pkg: meta.fnox.wrap is not a map of commands to variables; skipped"
        continue
      fi
      cmd="${cmd#c:}" var="${var#v:}"
      if [[ ! "$cmd" =~ ^[A-Za-z0-9_][A-Za-z0-9_-]*$ ]]; then
        [[ "$warned" == *" $pkg:$cmd "* ]] ||
          _fnox_wraps_warn "$pkg: meta.fnox.wrap: '$cmd' is not a command name (letters, digits, - and _); skipped"
        warned+="$pkg:$cmd "
        continue
      fi
      if [[ ! "$var" =~ ^[A-Z_][A-Z0-9_]*$ || "$var" == *__* ]]; then
        _fnox_wraps_warn "$pkg: meta.fnox.wrap.$cmd: '$var' is not a variable name ([A-Z_][A-Z0-9_]*, no __); skipped"
        continue
      fi
      printf '%s %s\n' "$cmd" "$var"
    done <<< "$out" | LC_ALL=C sort -u |
      awk '$1 != c { if (c != "") print line; c = $1; line = $1 } { line = line " " $2 } END { if (c != "") print line }'
  } > "$file.$$" && mv -f "$file.$$" "$file" || { rm -f "$file.$$"; return 1; }
}

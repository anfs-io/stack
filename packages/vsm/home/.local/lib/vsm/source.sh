#!/usr/bin/env bash
# The source vsm writes to: the person's, whose layer of stack/vsm ships accounts.yml and
# vaults.yml (<source>/packages/vsm/home/.config/vsm/). vsm never writes ~/.config/vsm: the files
# there are links, and what they point into is what the person commits.
#
#   VSM_SRC_DIR    the source's checkout (canonical)
#   VSM_SRC_ALIAS  its alias (anfs src list's `source`)
#   VSM_SRC_PKG    <checkout>/packages/vsm
#   VSM_SRC_FILES  <checkout>/packages/vsm/home/.config/vsm

VSM_SRC_DIR="" VSM_SRC_ALIAS="" VSM_SRC_PKG="" VSM_SRC_FILES=""
# Where a file of the package sits below a source's checkout
VSM_SRC_SUFFIX="packages/vsm/home/.config/vsm"

# A link's final target, physical, into REPLY; 1 when it does not resolve
_vsm_resolve() {
  local path="$1" dir target n=0
  while [[ -L "$path" ]]; do
    (( ++n < 40 )) || return 1
    dir=$(cd -P -- "${path%/*}" 2>/dev/null && pwd -P) || return 1
    target=$(readlink "$path")
    [[ "$target" == /* ]] || target="$dir/$target"
    path=$target
  done
  [[ -e "$path" ]] || return 1
  dir=$(cd -P -- "${path%/*}" && pwd -P) || return 1
  REPLY="$dir/${path##*/}"
}

# Set the VSM_SRC_* variables from a source's checkout
_vsm_source_set() {
  local dir="$1" link
  VSM_SRC_DIR=$dir
  VSM_SRC_PKG="$dir/packages/vsm"
  VSM_SRC_FILES="$dir/$VSM_SRC_SUFFIX"
  VSM_SRC_ALIAS=${dir##*/}
  # A local-path source is a link in the sources directory: its alias is the link's name
  for link in "$ANFS_SOURCES_HOME"/*; do
    [[ -L "$link" ]] || continue
    if [[ "$(anfs_canon "$link")" == "$dir" ]]; then VSM_SRC_ALIAS=${link##*/}; break; fi
  done
}

# The source the files in ~/.config/vsm link to. 0 and VSM_SRC_* set; 1 when neither file is
# there. A file that is not a link into a source's packages/vsm stops vsm.
vsm_source_from_links() {
  local f file shown
  for f in vaults.yml accounts.yml; do
    file="$VSM_CONFIG_HOME/$f"
    [[ -e "$file" || -L "$file" ]] || continue
    shown=$(anfs_display "$file")
    [[ -L "$file" ]] ||
      anfs_die "$shown is not a link into a source: vsm writes your source's packages/vsm/ (move the file there, then ppm install <source>/vsm)"
    _vsm_resolve "$file" || anfs_die "$shown is a dangling link (ppm install <source>/vsm again)"
    case "$REPLY" in
      */"$VSM_SRC_SUFFIX/$f") _vsm_source_set "${REPLY%/"$VSM_SRC_SUFFIX/$f"}"; return 0 ;;
      *) anfs_die "$shown links to $(anfs_display "$REPLY"), not into a source's $VSM_SRC_SUFFIX/" ;;
    esac
  done
  return 1
}

# The user sources `anfs src list --json` names (list: user), one alias per line
_vsm_user_sources() {
  local out
  out=$(anfs src list --json 2>/dev/null) || anfs_fail 69 "anfs src list failed: is core/anfs installed?"
  printf '%s' "$out" | yq -p json -r '.[] | select(.list == "user") | .source'
}

# The source to write to: the one the files link into; else <wanted> (--source), else
# VSM_SOURCE, else the one user source. Several and none named is a usage error naming them.
# Usage: vsm_source [wanted]
vsm_source() {
  local wanted="${1:-}" dir
  if vsm_source_from_links; then
    if [[ -n "$wanted" && "$wanted" != "$VSM_SRC_ALIAS" ]]; then
      cli_usage_err "your vsm files are in source $VSM_SRC_ALIAS, not $wanted ($(anfs_display "$VSM_CONFIG_HOME/accounts.yml") links there)"
    fi
    return 0
  fi
  [[ -n "$wanted" ]] || wanted=${VSM_SOURCE:-}
  if [[ -z "$wanted" ]]; then
    local -a users=()
    mapfile -t users < <(_vsm_user_sources)
    case ${#users[@]} in
      0) cli_usage_err "no source of yours (anfs src list shows none with list: user): add one with anfs src add, or pass --source" ;;
      1) wanted=${users[0]} ;;
      *) cli_usage_err "which source holds your vsm files? pass --source (or set VSM_SOURCE), one of: ${users[*]}" ;;
    esac
  fi
  dir=$(anfs_canon "$ANFS_SOURCES_HOME/$wanted") ||
    anfs_fail 1 "source $wanted is not at $(anfs_display "$ANFS_SOURCES_HOME/$wanted") (anfs src list)"
  _vsm_source_set "$dir"
  VSM_SRC_ALIAS=$wanted
}

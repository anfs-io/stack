#!/usr/bin/env bash
# The source vsm writes to: the person's, whose layer of anfs/vsm ships accounts.yml and
# vaults.yml (<source>/packages/vsm/home/.config/vsm/). vsm never writes ~/.config/vsm: the files
# there are links, and what they point into is what the person commits.
#
#   VSM_SRC_DIR    the source's checkout (canonical)
#   VSM_SRC_ALIAS  its id (anfs source list's `source`: <org>/<label>; <org>/anfs, the organisation's
#                  default source)
#   VSM_SRC_ORG    its organisation, the namespace of its packages (ppm install <org>/vsm)
#   VSM_SRC_PKG    <checkout>/packages/vsm
#   VSM_SRC_FILES  <checkout>/packages/vsm/home/.config/vsm

VSM_SRC_DIR="" VSM_SRC_ALIAS="" VSM_SRC_ORG="" VSM_SRC_PKG="" VSM_SRC_FILES=""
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

# The source id of checkout <dir> (canonical), into REPLY: the sources' own layout read back
# (sources/<org>/<label>, the id itself: <org>/anfs for an organisation's default source), a
# local-path source by the link there that points at it; 1 when <dir> is no source's checkout
_vsm_source_id() {
  local dir="$1" home rel link
  home=$(anfs_canon "$ANFS_SOURCES_HOME" 2>/dev/null) || return 1
  _vsm_rel_id() {
    [[ "$1" != */*/* && "$1" == */* ]] || return 1
    REPLY="$1"
  }
  if [[ "$dir" == "$home"/* ]] && _vsm_rel_id "${dir#"$home"/}"; then return 0; fi
  for link in "$home"/*/*; do
    [[ -L "$link" && "$(anfs_canon "$link")" == "$dir" ]] || continue
    _vsm_rel_id "${link#"$home"/}" && return 0
  done
  return 1
}

# Set the VSM_SRC_* variables from a source's checkout
_vsm_source_set() {
  local dir="$1"
  VSM_SRC_DIR=$dir
  VSM_SRC_PKG="$dir/packages/vsm"
  VSM_SRC_FILES="$dir/$VSM_SRC_SUFFIX"
  VSM_SRC_ALIAS="" VSM_SRC_ORG=""
  if _vsm_source_id "$dir"; then VSM_SRC_ALIAS=$REPLY VSM_SRC_ORG=${REPLY%%/*}; fi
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

# `anfs source list --json`, once a process
_VSM_SRC_JSON=""
_vsm_src_json() {
  [[ -n "$_VSM_SRC_JSON" ]] || _VSM_SRC_JSON=$(anfs source list --json 2>/dev/null) ||
    anfs_fail 69 "anfs source list failed: is anfs/anfs installed?"
  REPLY=$_VSM_SRC_JSON
}

# The person's sources: those the machine's organizations.yml declares (`anfs source list`'s
# layer: machine), one id per line
_vsm_user_sources() {
  _vsm_src_json
  printf '%s' "$REPLY" | yq -p json -r '.[] | select(.layer == "machine") | .source'
}

# The source to write to: the one the files link into; else <wanted> (--source), else
# VSM_SOURCE, else the one user source. Several and none named is a usage error naming them. A
# bare <org> is that organisation's default source, <org>/anfs.
# Usage: vsm_source [wanted]
vsm_source() {
  local wanted="${1:-}" dir
  [[ -z "$wanted" || "$wanted" == */* ]] || wanted="$wanted/anfs"
  if vsm_source_from_links; then
    if [[ -n "$wanted" && "$wanted" != "$VSM_SRC_ALIAS" ]]; then
      cli_usage_err "your vsm files are in source $VSM_SRC_ALIAS, not $wanted ($(anfs_display "$VSM_CONFIG_HOME/accounts.yml") links there)"
    fi
    return 0
  fi
  [[ -n "$wanted" ]] || wanted=${VSM_SOURCE:-}
  [[ -z "$wanted" || "$wanted" == */* ]] || wanted="$wanted/anfs"
  if [[ -z "$wanted" ]]; then
    local -a users=()
    mapfile -t users < <(_vsm_user_sources)
    case ${#users[@]} in
      0) cli_usage_err "no source of yours (anfs source list shows none in the machine's organizations.yml, layer: machine): add your organisation with anfs organization add, or pass --source" ;;
      1) wanted=${users[0]} ;;
      *) cli_usage_err "which source holds your vsm files? pass --source (or set VSM_SOURCE), one of: ${users[*]}" ;;
    esac
  fi
  _vsm_src_json
  local path
  path=$(W="$wanted" yq -p json -r '.[] | select(.source == strenv(W)) | .path // ""' <<< "$REPLY")
  [[ -n "$path" ]] || anfs_fail 1 "no source $wanted (anfs source list)"
  dir=$(anfs_canon "$path") ||
    anfs_fail 1 "source $wanted is not at $(anfs_display "$path") (anfs source update $wanted)"
  _vsm_source_set "$dir"
  VSM_SRC_ALIAS=$wanted VSM_SRC_ORG=${wanted%%/*}
}

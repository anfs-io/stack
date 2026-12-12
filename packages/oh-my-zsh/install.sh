# oh-my-zsh: oh-my-zsh, powerlevel10k and zsh-history-substring-search, each a git checkout under
# $XDG_DATA_HOME/omz at the commit `pins` (beside this file) names. 10-lib/oh-my-zsh.zsh loads them.

# The pins file of this package: beside this install.sh, which ppm sources from the package
_omz_pins() { echo "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/pins"; }

# Check <dir> out at <commit> from <url>: cloned when missing, fetched only when the commit is not
# there yet, left alone when it is checked out already. A detached HEAD: the pin is the version.
_omz_checkout() {
  local dir="$1" url="$2" commit="$3" head fresh=false
  if [[ ! -e "$dir/.git" ]]; then
    if [[ -e "$dir" && -n "$(ls -A "$dir" 2>/dev/null)" ]]; then
      ppm_fail "$dir is there and is not a git checkout; move it aside and install again"
      return 1
    fi
    git clone -q --no-checkout "$url" "$dir" || { ppm_fail "could not clone $url into $dir"; return 1; }
    fresh=true
  fi
  head=$(git -C "$dir" rev-parse -q --verify HEAD 2>/dev/null) || head=""
  # At the pin already, detached (a checkout made before the pins was on a branch): nothing to do
  if ! $fresh && [[ "$head" == "$commit" ]] && ! git -C "$dir" symbolic-ref -q HEAD >/dev/null; then
    return 0
  fi
  if ! git -C "$dir" cat-file -e "$commit^{commit}" 2>/dev/null; then
    git -C "$dir" fetch -q "$url" "$commit" 2>/dev/null || git -C "$dir" fetch -q "$url" \
      || { ppm_fail "could not fetch $commit from $url into $dir"; return 1; }
  fi
  git -C "$dir" -c advice.detachedHead=false checkout -q --detach "$commit" \
    || { ppm_fail "could not check $dir out at $commit (local changes? git -C $dir status)"; return 1; }
  debug "$dir at $commit"
}

post_install() {
  local root="${XDG_DATA_HOME:?}/omz" pins dir url commit
  pins=$(_omz_pins)
  [[ -r "$pins" ]] || { ppm_fail "no pins file at $pins"; return 1; }
  # oh-my-zsh first ('.'): the others are inside its tree (custom/ is ignored by its git)
  while read -r dir url commit; do
    [[ -n "$dir" && "$dir" != \#* ]] || continue
    [[ "$dir" == . ]] && dir="$root" || dir="$root/$dir"
    _omz_checkout "$dir" "$url" "$commit" || return 1
  done < "$pins"
  # stack/zsh before 0.2.0 kept zcomp's generated completions in custom/completions. oh-my-zsh
  # puts that directory on fpath ahead of $PPM_FPATH ($XDG_DATA_HOME/zsh/completions), so its
  # stale copies would win over the fresh ones anfs_complete writes: it goes. Nothing in it is migrated (it
  # writes each again); oh-my-zsh's git ignores custom/, so this is none of its files.
  rm -rf "$root/custom/completions"
}

post_remove() {
  rm -rf "${XDG_DATA_HOME:?}/omz" "${XDG_CACHE_HOME:?}/oh-my-zsh" "${XDG_CACHE_HOME:?}"/p10k-*
}

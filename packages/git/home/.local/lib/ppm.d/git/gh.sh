# ppm.d/git/gh.sh — gh's token for a hook or a script, as the shell's gh gets it (anfs/git)
#
# git_gh_env: export GH_TOKEN when it is not set and fnox resolves it, through anfs/fnox's own
# wrapper (sh/20-tools/fnox.sh's fnox_wrap), so by the same rule as the shell's `gh`:
# GH__GH_TOKEN (a token declared for gh alone, `--for gh`) over GH_TOKEN within a scope, the
# nearer scope first. fnox.sh writes fnox's generated global config first when no shell has run
# it yet (onboarding). Without fnox or anfs/fnox's fnox.sh: nothing. anfs/git's setup steps and
# git-account source this file from the package; a ppm extension (~/.local/lib/ppm.d/git/), so
# another package's hook may call it too.
git_gh_env() {
  local fnox_sh="${XDG_CONFIG_HOME:-$HOME/.config}/sh/20-tools/fnox.sh" token
  [[ -z "${GH_TOKEN:-}" && -f "$fnox_sh" ]] && command -v fnox >/dev/null 2>&1 || return 0
  # A bash of its own: fnox.sh defines its functions there and, without ANFS_SHELL, activates
  # nothing. gh is a function that prints what the wrapper exports to it: the real gh never runs
  token=$(ANFS_SHELL='' "${BASH:-bash}" --norc --noprofile -c '
    . "$1" || exit 1
    gh() { printf %s "${GH_TOKEN-}"; }
    fnox_wrap gh GH_TOKEN && gh' _ "$fnox_sh" 2>/dev/null) && [[ -n "$token" ]] || return 0
  export GH_TOKEN="$token"
}

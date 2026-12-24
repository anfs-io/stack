#!/usr/bin/env bats
# One sh/ tier for both shells (shell-frameworks/02-portable): every shipped ~/.config/sh/ file of
# core, stack, cnfs and rjayroach parses in bash and in zsh, and every snippet of the four sources
# loads in zsh -i and bash -i, with the tools absent and with them stubbed, and the same helpers
# are there in both. The sources are the checkouts beside this one (zsh's helper.bash).
# Run: bats packages/bash/tests </dev/null

load ../../zsh/tests/helper

setup() {
  zsh_home
  "$BASH_BIN" -c '[ "${BASH_VERSINFO[0]}${BASH_VERSINFO[1]}" -ge 52 ]' || skip "$BASH_BIN is older than 5.2"
}

@test "every sh/ file of the four sources parses in bash and in zsh" {
  local src f n=0 bad=""
  for src in "$CORE" "$STACK" "$CNFS" "$RJAYROACH"; do
    [ -d "$src/packages" ] || skip "no checkout at $src"
    while IFS= read -r f; do
      n=$((n + 1))
      "$BASH_BIN" -n "$f" 2>>"$T/err" || bad="$bad bash:$f"
      zsh -n "$f" 2>>"$T/err" || bad="$bad zsh:$f"
    done < <(find "$src"/packages/*/home/.config/sh -name '*.sh' 2>/dev/null)
  done
  cat "$T/err"
  [ -z "$bad" ] || { echo "does not parse:$bad"; false; }
  [ "$n" -gt 40 ]
}

@test "every snippet of the four sources loads in zsh and in bash, tools absent, nothing on stderr" {
  link_all_sources
  zrun 'print ok'
  echo "zsh: $stderr"
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
  [ -z "$stderr" ]
  brun 'echo ok'
  echo "bash: $stderr"
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
  [ -z "$stderr" ]
}

@test "and with mise, fzf, podman and ppm stubbed on PATH, nothing on stderr" {
  link_all_sources
  stub_tools
  zrun 'print ok'
  echo "zsh: $stderr"
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
  [ -z "$stderr" ]
  brun 'echo ok'
  echo "bash: $stderr"
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
  [ -z "$stderr" ]
}

@test "the same helpers in both: os, load_conf, mconf, sconf, gacp, git-status, anfs_complete and the cc functions" {
  link_all_sources
  stub_tools
  # cc and its kin are functions of anfs/claude (an alias of the old version is unaliased)
  local check='for f in os load_conf mconf sconf gacp git-status anfs_complete cc cc-continue cc-resume cc-yolo; do
  typeset -f "$f" >/dev/null || echo "missing $f"
done
alias cc'
  zrun "$check"
  [ "$status" -eq 1 ]               # alias cc: there is none
  [ -z "$output" ]
  brun "$check"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "completions are cached in both shells, and loaded from the cache on the next start" {
  link_all_sources
  stub_tools
  zrun 'print -r -- $_comps[mise]'
  [ "$output" = _mise ]
  [ -s "$XDG_DATA_HOME/zsh/completions/_mise" ]
  brun 'complete -p mise'
  [ "$output" = "complete -W '' mise" ]
  [ -s "$XDG_CACHE_HOME/bash/completions/mise" ]
  # the second start: the cache is sourced, not regenerated
  touch -t 202001010000 "$STUB/mise"
  printf '# marker\ncomplete -W "" mise\n' > "$XDG_CACHE_HOME/bash/completions/mise"
  brun 'complete -p mise'
  [ "$output" = "complete -W '' mise" ]
  grep -q marker "$XDG_CACHE_HOME/bash/completions/mise"
}

@test "git: gacp reads the message when none is given, in both shells" {
  [ -d "$CORE/packages/core" ] || skip "no core checkout at $CORE"
  link_pkg "$STACK/packages/zsh" 3>/dev/null
  link_pkg "$STACK/packages/bash" 3>/dev/null
  link_pkg "$CORE/packages/core" 3>/dev/null
  link_pkg "$STACK/packages/git" 3>>"$T/conflicts"
  # gacp is a content package's, the reference's git (anfs-k0ski): not in the framework
  GACP_PKG=$(grep -l '^gacp()' "$STACK"/packages/*/home/.config/sh/20-tools/*.sh 2>/dev/null | head -n 1)
  [ -n "$GACP_PKG" ] || skip "no package of $STACK has gacp (a content package's, anfs-k0ski)"
  link_pkg "${GACP_PKG%/home/*}" 3>>"$T/conflicts"
  cat > "$STUB/git" <<'SH'
#!/bin/sh
echo "git $*" >> "$GIT_LOG"
[ "$1" = push ] && { echo "push failed" >&2; exit 7; }
exit 0
SH
  chmod +x "$STUB/git"
  # bash: read -e from stdin (no terminal); _gacp_run reports a failure on stderr, with its status
  env -i HOME="$HOME" TERM=dumb PATH="$STUB:/usr/bin:/bin" HOMEBREW_PREFIX="$T/no-homebrew" GIT_LOG="$T/git.log" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" XDG_DATA_HOME="$XDG_DATA_HOME" XDG_STATE_HOME="$XDG_STATE_HOME" \
    XDG_CACHE_HOME="$XDG_CACHE_HOME" ANFS_LIB="$TEST_ANFS_LIB" \
    "$BASH_BIN" --rcfile "$HOME/.bashrc" -i -c 'gacp <<<"typed message"; echo "rc=$?"' </dev/null >"$T/out" 2>"$T/err" || true
  grep -qx 'rc=7' "$T/out"
  grep -q "gacp: 'git push' failed (exit 7):" "$T/err"
  grep -q "^push failed" "$T/err"
  grep -qx 'git commit -m typed message' "$T/git.log"
  # zsh, with the message as an argument
  : > "$T/git.log"
  env -i HOME="$HOME" TERM=dumb PATH="$STUB:/usr/bin:/bin" HOMEBREW_PREFIX="$T/no-homebrew" GIT_LOG="$T/git.log" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" XDG_DATA_HOME="$XDG_DATA_HOME" XDG_STATE_HOME="$XDG_STATE_HOME" \
    XDG_CACHE_HOME="$XDG_CACHE_HOME" ZDOTDIR="$ZDOTDIR" ANFS_LIB="$TEST_ANFS_LIB" \
    zsh -i -c 'gacp "an argument"; echo "rc=$?"' </dev/null >"$T/out" 2>"$T/err" || true
  grep -qx 'rc=7' "$T/out"
  grep -q "gacp: 'git push' failed (exit 7):" "$T/err"
  grep -qx 'git commit -m an argument' "$T/git.log"
}

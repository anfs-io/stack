#!/usr/bin/env bats
# stack/bash: .bashrc in a temp HOME with every XDG_* inside it, bash -i (5.2+) run there.
# Run: bats packages/bash/tests </dev/null

load ../../zsh/tests/helper

setup() {
  zsh_home
  link_pkg "$STACK/packages/bash" 3>/dev/null
  "$BASH_BIN" -c '[ "${BASH_VERSINFO[0]}${BASH_VERSINFO[1]}" -ge 52 ]' || skip "$BASH_BIN is older than 5.2"
}

@test "plain bash starts with no error or warning" {
  brun 'echo ok'
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
  [ -z "$stderr" ]
}

@test "plain bash: no framework, bash's own prompt, and PROMPT_COMMAND only what snippets add" {
  tier_snippet sh 20-tools hook.sh <<<'_t_hook() { :; }; PROMPT_COMMAND+=(_t_hook)'
  brun 'echo "$PS1"; declare -p PROMPT_COMMAND; echo "${OSH-none}"; alias | wc -l; declare -F | grep -c _omb_ || true'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "${lines[0]}" = '\s-\v\$ ' ]
  [ "${lines[1]}" = 'declare -a PROMPT_COMMAND=([0]="_t_hook")' ]
  [ "${lines[2]}" = none ]
  [ "$(echo "${lines[3]}" | tr -d ' ')" = 0 ]
  [ "${lines[4]}" = 0 ]
}

@test "ANFS_SHELL is bash, and not exported" {
  brun 'echo "$ANFS_SHELL"; env | grep -c "^ANFS_SHELL=" || true'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = bash ]
  [ "${lines[1]}" = 0 ]
  # an exported one from a parent shell is not passed on either
  run env -i HOME="$HOME" TERM=dumb PATH=/usr/bin:/bin HOMEBREW_PREFIX="$T/no-homebrew" ANFS_SHELL=zsh \
    "$BASH_BIN" --rcfile "$HOME/.bashrc" -i -c 'echo "$ANFS_SHELL"; env | grep -c "^ANFS_SHELL=" || true' </dev/null
  [ "${lines[-2]}" = bash ]
  [ "${lines[-1]}" = 0 ]
}

@test "the bands load band-major: sh/ then bash/ in each band, band by band" {
  tier_snippet sh 10-lib a.sh <<<'order+=(sh/10-lib)'
  tier_snippet bash 10-lib b.bash <<<'order+=(bash/10-lib)'
  tier_snippet sh 20-tools c.sh <<<'order+=(sh/20-tools)'
  tier_snippet bash 00-env d.bash <<<'order+=(bash/00-env)'
  tier_snippet sh 00-env e.sh <<<'order=(); order+=(sh/00-env)'
  tier_snippet bash 30-ui f.bash <<<'order+=(bash/30-ui)'
  # not in a band, or not the tier's extension: never loaded
  tier_snippet sh . top.sh <<<'order+=(top)'
  tier_snippet bash 20-tools g.sh <<<'order+=(wrong-ext)'
  brun 'echo "${order[*]}"'
  [ "$status" -eq 0 ]
  [ "$output" = "sh/00-env bash/00-env sh/10-lib bash/10-lib sh/20-tools bash/30-ui" ]
}

@test "a reload (core/ppm's _ppm_shell_reload: .bashrc again) loads the same, without error" {
  tier_snippet sh 00-env e.sh <<<'loads=$((${loads:-0} + 1))'
  brun '. "$HOME/.bashrc"; echo "$loads"'
  [ "$status" -eq 0 ]
  [ "$output" = 2 ]
  [ -z "$stderr" ]
}

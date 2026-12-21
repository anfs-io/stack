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

# bash -l -c <script> (a login shell, not interactive: su -l -c, pmm exec, ssh host cmd, cron's
# bash -l), in the temp HOME, as brun runs bash -i
lrun() {
  status=0
  output=$(env -i HOME="$HOME" USER="${USER:-test}" LOGNAME="${USER:-test}" TERM=dumb LANG=C.UTF-8 \
    PATH="$STUB:/usr/bin:/bin:/usr/sbin:/sbin" ANFS_LIB="$TEST_ANFS_LIB" \
    timeout 30 "$BASH_BIN" -l -c "$1" </dev/null 2>"$BATS_TEST_TMPDIR/stderr") || status=$?
  stderr=$(cat "$BATS_TEST_TMPDIR/stderr")
  mapfile -t lines <<< "$output"
}

@test "a non-interactive login shell gets the environment: ~/.local/bin, brew, XDG, the 00-env band (anfs-l64j)" {
  mkdir -p "$HOME/.local/bin" "$T/brew/bin"
  # anfs: its shell init, the line the rc evals, as core's prints it (the loader from ANFS_LIB)
  printf '#!/bin/sh\n[ "$1 $2" = "shell init" ] || exit 1\necho ". \\"\\$ANFS_LIB/shell.sh\\" && anfs_shell_load \\"\\$XDG_CONFIG_HOME\\" $3"\n' > "$HOME/.local/bin/anfs"
  printf '#!/bin/sh\necho yq\n' > "$T/brew/bin/yq"
  # brew shellenv, as Homebrew prints it, for a prefix found at the rc's places: stubbed by name
  printf '#!/bin/sh\necho "export HOMEBREW_PREFIX=%s; export PATH=%s/bin:\\$PATH"\n' "$T/brew" "$T/brew" > "$T/brew/bin/brew"
  chmod +x "$HOME/.local/bin/anfs" "$T/brew/bin/yq" "$T/brew/bin/brew"
  sed "s|/opt/homebrew /home/linuxbrew/.linuxbrew|$T/brew|" "$STACK/packages/bash/home/.bashrc" > "$T/bashrc"
  rm "$HOME/.bashrc" && cp "$T/bashrc" "$HOME/.bashrc"
  tier_snippet sh 00-env e.sh <<<'export T_ENV=env'
  tier_snippet sh 20-tools t.sh <<<'export T_TOOLS=tools'
  lrun 'command -v anfs; command -v yq; echo "$XDG_STATE_HOME"; echo "${T_ENV:-none} ${T_TOOLS:-none}"'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "${lines[0]}" = "$HOME/.local/bin/anfs" ]
  [ "${lines[1]}" = "$T/brew/bin/yq" ]
  [ "${lines[2]}" = "$HOME/.local/state" ]
  # the interactive rest (tools, completion, the prompt) is not loaded
  [ "${lines[3]}" = "env none" ]
}

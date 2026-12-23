#!/usr/bin/env bats
# home/.config/sh/20-tools/herdr.sh: hca's command line (through the login shell, each argument
# quoted so the shell gets it back unchanged), its options, and the completion, in bash and zsh.
# zsh's parts run where zsh is installed (macOS has it; a Debian server may not: skipped there).
# Run: timeout 300 bats packages/herdr/tests </dev/null

load helper
setup() {
  herdr_setup
  SNIPPET="$PKG/home/.config/sh/20-tools/herdr.sh"
  # a stub hc that prints each argument it gets on its own line
  printf '#!/bin/sh\nfor a in "$@"; do printf "[%%s]\\n" "$a"; done\n' > "$STUBS/hc"
  chmod +x "$STUBS/hc"
  SHELLS=(bash)
  ! command -v zsh >/dev/null 2>&1 || SHELLS+=(zsh)
}

need_zsh() { command -v zsh >/dev/null 2>&1 || skip "zsh is not installed"; }

# insh <bash|zsh> <code>: the snippet sourced in that shell, as the rc does, then <code>
insh() {
  local sh="$1"; shift
  case "$sh" in
    bash) "$HOOK_BASH" -c 'ANFS_SHELL=bash; complete() { echo "complete $*" >> "$STATE/complete"; }; source "$1"; eval "$2"' _ "$SNIPPET" "$1" ;;
    zsh) zsh -fc 'ANFS_SHELL=zsh; compdef() { echo "compdef $*" >> "$STATE/complete"; }; source "$1"; eval "$2"' _ "$SNIPPET" "$1" ;;
  esac
}

@test "the snippet parses in bash 3.2, bash and zsh" {
  /bin/bash -n "$SNIPPET"
  "$HOOK_BASH" -n "$SNIPPET"
  [[ " ${SHELLS[*]} " != *" zsh "* ]] || zsh -n "$SNIPPET"
}

@test "without hc on PATH the snippet defines nothing" {
  rm "$STUBS/hc"
  run insh bash 'type hca'
  [ "$status" -ne 0 ]
}

@test "hca <agent>: hc run -- \$SHELL -lic '<agent>'" {
  for sh in "${SHELLS[@]}"; do
    SHELL=/bin/zsh run insh "$sh" 'hca pi'
    [ "$status" -eq 0 ]
    [ "$output" = $'[run]\n[--]\n[/bin/zsh]\n[-lic]\n[\'pi\']' ]
  done
}

@test "hca quotes every argument so the shell gets it back as it was" {
  for sh in "${SHELLS[@]}"; do
    SHELL=/bin/sh run insh "$sh" "hca printf '%s|' \"it's\" 'a b' '\$HOME' '\`x\`' '' 'back\\\\slash'"
    [ "$status" -eq 0 ]
    line=$(printf '%s\n' "$output" | sed -n '5s/^\[\(.*\)\]$/\1/p')
    # what the login shell would run, run by sh: each argument back unchanged
    run sh -c "$line"
    [ "$output" = "it's|a b|\$HOME|\`x\`||back\\\\slash|" ] || { echo "$sh: $line -> $output"; false; }
  done
}

@test "hca passes hc run's options through, values included, before --" {
  for sh in "${SHELLS[@]}"; do
    SHELL=/bin/zsh run insh "$sh" 'hca --bg --name fix --cwd "/tmp/a b" --keep claude --resume'
    [ "$output" = $'[run]\n[--bg]\n[--name]\n[fix]\n[--cwd]\n[/tmp/a b]\n[--keep]\n[--]\n[/bin/zsh]\n[-lic]\n[\'claude\' \'--resume\']' ]
  done
}

@test "hca -- ends the options; HCA_SHELL picks the shell" {
  HCA_SHELL=/usr/bin/fish run insh bash 'hca --bg -- -weird'
  [ "$output" = $'[run]\n[--bg]\n[--]\n[/usr/bin/fish]\n[-lic]\n[\'-weird\']' ]
}

@test "hca with no agent, or an option missing its value, is a usage error" {
  for sh in "${SHELLS[@]}"; do
    run insh "$sh" 'hca --bg'
    [ "$status" -eq 64 ] && [[ "$output" == *"usage: hca"* ]]
    run insh "$sh" 'hca --name'
    [ "$status" -eq 64 ] && [[ "$output" == *"--name needs a value"* ]]
  done
}

@test "completion is registered in each shell" {
  insh bash ':'
  grep -qx "complete -o filenames -F _hc_complete hc" "$STATE/complete"
  grep -qx "complete -c hca" "$STATE/complete"
  need_zsh
  insh zsh ':'
  grep -qx "compdef _hc_complete hc" "$STATE/complete"
  grep -qx "compdef _precommand hca" "$STATE/complete"
}

@test "bash completion: commands, then a group's subcommands" {
  run insh bash 'COMP_WORDS=(hc se); COMP_CWORD=1; _hc_complete; echo "${COMPREPLY[*]}"'
  [[ "${lines[-1]}" == "send server" ]]
  run insh bash 'COMP_WORDS=(hc server st); COMP_CWORD=2; _hc_complete; echo "${COMPREPLY[*]}"'
  [[ "${lines[-1]}" == "start stop status" ]]
  run insh bash 'COMP_WORDS=(hc machine ""); COMP_CWORD=2; _hc_complete; echo "${COMPREPLY[*]}"'
  [[ "${lines[-1]}" == "add ls login update rename rm" ]]
}

@test "zsh completion: the same lists through compadd" {
  need_zsh
  run insh zsh 'compadd() { echo "compadd $*"; }; _files() { echo files; }
    CURRENT=2; words=(hc ""); _hc_complete
    CURRENT=3; words=(hc file ""); _hc_complete
    CURRENT=3; words=(hc run ""); _hc_complete'
  [[ "$output" == *"compadd -a _hc_cmds"* ]]
  [[ "$output" == *"compadd -- read write edit"* ]]
  [[ "$output" == *"files"* ]]
}

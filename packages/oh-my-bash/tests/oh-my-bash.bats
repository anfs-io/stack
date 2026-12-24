#!/usr/bin/env bats
# anfs/oh-my-bash on anfs/bash: the loading snippet against a local stub of oh-my-bash (no network),
# removing it, and install.sh's pinned checkout against a local bare repository.
# Run: bats packages/oh-my-bash/tests </dev/null

load ../../zsh/tests/helper

PKG="$STACK/packages/oh-my-bash"

setup() {
  zsh_home
  "$BASH_BIN" -c '[ "${BASH_VERSINFO[0]}${BASH_VERSINFO[1]}" -ge 52 ]' || skip "$BASH_BIN is older than 5.2"
  link_pkg "$STACK/packages/bash" 3>/dev/null
  link_pkg "$PKG" 3>/dev/null
  OMB_LOG="$T/omb.log"
  : > "$OMB_LOG"
}

# A stand-in for oh-my-bash.sh: records that it was sourced and what it was given; loads lib/ as
# oh-my-bash does (a name in $OSH_CUSTOM/lib/ wins over $OSH/lib/'s); registers the completions it
# was asked for; defines an alias; and its theme chains a prompt hook, as
# _omb_util_add_prompt_command does. Its own lib/bourne-shell.sh loads bash-completion again, as
# upstream's does.
stub_omb() {
  mkdir -p "$XDG_DATA_HOME/omb/lib"
  cat > "$XDG_DATA_HOME/omb/lib/bourne-shell.sh" <<B
echo "upstream bourne-shell: bash-completion again" >> $OMB_LOG
B
  cat > "$XDG_DATA_HOME/omb/oh-my-bash.sh" <<B
echo "sourced theme=\$OSH_THEME plugins=\${plugins[*]} aliases=\${aliases[*]} update=\$DISABLE_AUTO_UPDATE cache=\$OSH_CACHE_DIR custom=\$OSH_CUSTOM" >> $OMB_LOG
echo "completions=\${completions[*]}" >> $OMB_LOG
_omb_util_alias_delayed() { echo "delayed alias \$1" >> $OMB_LOG; }
_omb_seen=" "
for _omb_f in "\$OSH"/lib/*.sh "\$OSH_CUSTOM"/lib/*.sh; do
  _omb_n=\${_omb_f##*/}
  [[ \$_omb_seen == *" \$_omb_n "* ]] && continue
  _omb_seen+="\$_omb_n "
  if [[ -f \$OSH_CUSTOM/lib/\$_omb_n ]]; then . "\$OSH_CUSTOM/lib/\$_omb_n"; else . "\$OSH/lib/\$_omb_n"; fi
done
for _omb_c in "\${completions[@]}"; do complete -W omb "\$_omb_c"; done
alias gst='git status'
_omb_directories_cd() { builtin cd "\$@"; }
alias cd='_omb_directories_cd' 1='cd -' 2='cd -2'
_omb_theme_PROMPT_COMMAND() { PS1='stub> '; }
PROMPT_COMMAND+=(_omb_theme_PROMPT_COMMAND)
set -o noclobber
B
}

# Run every PROMPT_COMMAND entry, as bash does before a prompt (bash -c shows none)
prompt='for _c in "${PROMPT_COMMAND[@]}"; do eval "$_c"; done'

@test "oh-my-bash is sourced once, from the snippet, with the theme, plugins, aliases and its updater off" {
  stub_omb
  brun "echo \"\$OSH\"; alias gst; $prompt; echo \"\$PS1\""
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "${lines[0]}" = "$XDG_DATA_HOME/omb" ]
  [ "${lines[1]}" = "alias gst='git status'" ]
  [ "${lines[2]}" = 'stub> ' ]
  [ "$(grep -c '^sourced' "$OMB_LOG")" -eq 1 ]
  # oh-my-bash's own defaults: a framework package (anfs-k0ski)
  grep -qx "sourced theme=font plugins=git bashmarks aliases=general update=true cache=$XDG_CACHE_HOME/oh-my-bash custom=$XDG_CONFIG_HOME/oh-my-bash" "$OMB_LOG"
  [ -d "$XDG_CACHE_HOME/oh-my-bash" ]
}

@test "a reload (. ~/.bashrc) does not load oh-my-bash again, nor add its hook twice" {
  stub_omb
  brun '. "$HOME/.bashrc"; declare -p PROMPT_COMMAND'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(grep -c '^sourced' "$OMB_LOG")" -eq 1 ]
  [ "$output" = 'declare -a PROMPT_COMMAND=([0]="_omb_theme_PROMPT_COMMAND")' ]
}

@test "the package's lib/bourne-shell.sh is loaded in place of upstream's: no second bash-completion" {
  stub_omb
  brun 'echo ok'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  ! grep -q 'upstream bourne-shell' "$OMB_LOG"
  grep -qx 'delayed alias ls' "$OMB_LOG"
}

@test "PROMPT_COMMAND entries of other packages survive: chained before and after, and put back if dropped" {
  stub_omb
  # mise and fnox prepend a string; ssh appends an array entry
  tier_snippet sh 00-env early.sh <<<'_t_early() { :; }; PROMPT_COMMAND="_t_early${PROMPT_COMMAND:+;$PROMPT_COMMAND}"'
  tier_snippet sh 20-tools late.sh <<<'_t_late() { :; }; PROMPT_COMMAND+=(_t_late)'
  brun 'declare -p PROMPT_COMMAND'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$output" = 'declare -a PROMPT_COMMAND=([0]="_t_early" [1]="_omb_theme_PROMPT_COMMAND" [2]="_t_late")' ]
  # a theme that assigns PROMPT_COMMAND instead of chaining: the snippet puts the early entry back
  echo 'PROMPT_COMMAND=(_omb_theme_PROMPT_COMMAND)' >> "$XDG_DATA_HOME/omb/oh-my-bash.sh"
  brun "declare -p PROMPT_COMMAND; $prompt; echo \"\$PS1\""
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "${lines[0]}" = 'declare -a PROMPT_COMMAND=([0]="_omb_theme_PROMPT_COMMAND" [1]="_t_early" [2]="_t_late")' ]
  [ "${lines[1]}" = 'stub> ' ]
}

@test "a tool's own completion still completes (anfs_complete, after oh-my-bash)" {
  [ -d "$CORE/packages/core" ] || skip "no core checkout at $CORE (ANFS_TEST_CORE)"
  stub_omb
  link_pkg "$CORE/packages/core" 3>/dev/null
  printf '#!/bin/sh\n[ "$*" = "completion bash" ] && echo "complete -W \\"alpha beta\\" mytool"\n' > "$STUB/mytool"
  chmod +x "$STUB/mytool"
  tier_snippet sh 20-tools mytool.sh <<<'anfs_complete mytool'
  brun 'complete -p mytool; compgen -W "$(complete -p mytool | sed "s/.*-W .\(.*\). mytool/\1/")" al'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "${lines[0]}" = "complete -W 'alpha beta' mytool" ]
  [ "${lines[1]}" = alpha ]
}

@test "oh-my-bash's completions only for commands nothing else completes, nor bash-completion would" {
  stub_omb
  brun 'echo ok'
  grep -qx 'completions=git ssh' "$OMB_LOG"
  # git completed already (brew's bash_completion.d); ssh in bash-completion's directory, loaded on use
  : > "$OMB_LOG"
  mkdir -p "$XDG_DATA_HOME/bash-completion/completions"
  echo '# ssh' > "$XDG_DATA_HOME/bash-completion/completions/ssh"
  tier_snippet sh 00-env bc.sh <<<'BASH_COMPLETION_VERSINFO=(2 18 0); complete -W mine git'
  brun 'complete -p git; complete -p ssh 2>/dev/null || echo "ssh: none yet"'
  [ "$status" -eq 0 ]
  grep -qx 'completions=' "$OMB_LOG"
  [ "${lines[0]}" = "complete -W 'mine' git" ]
  [ "${lines[1]}" = "ssh: none yet" ]
}

@test "an alias oh-my-bash also defines is ours: sh/20-tools/ loads after bash/10-lib/ (band-major)" {
  [ -d "$CORE/packages/core" ] || skip "no core checkout at $CORE (ANFS_TEST_CORE)"
  stub_omb
  # anfs/reference-git's sh/20-tools/reference-git.sh defines both (a content package's, anfs-k0ski);
  # and oh-my-bash's git plugin has gam, which anfs/gam's function takes back
  printf "alias gmv='git mv -v'\nalias gpl='git pull --rebase'\nalias gam='command git am'\n" >> "$XDG_DATA_HOME/omb/oh-my-bash.sh"
  link_pkg "$CORE/packages/core" 3>/dev/null
  link_pkg "$STACK/packages/git" 3>/dev/null
  link_pkg "$STACK/packages/reference-git" 3>/dev/null
  link_pkg "$STACK/packages/gam" 3>/dev/null
  brun 'alias gmv gpl gst; type -t gam'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "${lines[0]}" = "alias gmv='git mv'" ]
  [ "${lines[1]}" = "alias gpl='git pull'" ]
  [ "${lines[2]}" = "alias gst='git status'" ]
  [ "${lines[3]}" = function ]
}

@test "a cd function (mise's, 00-env) is not bypassed: oh-my-bash's cd alias and the 2..9 it serves go" {
  stub_omb
  tier_snippet sh 00-env mycd.sh <<<'cd() { echo "my cd"; builtin cd "$@"; }'
  brun 'type -t cd; alias cd 2 2>&1; alias 1; cd /'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = function ]
  [[ "${lines[1]}" == *"cd: not found" ]]
  [[ "${lines[2]}" == *"2: not found" ]]
  [ "${lines[3]}" = "alias 1='cd -'" ]
  [ "${lines[4]}" = "my cd" ]
}

@test "noclobber, which oh-my-bash turns on, is off: > replaces a file, as in zsh" {
  stub_omb
  brun 'echo a > "$HOME/f"; echo b > "$HOME/f"; cat "$HOME/f"; [[ $- == *C* ]] && echo on || echo off'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = b ]
  [ "${lines[1]}" = off ]
}

@test "removed (no checkout), the snippet still linked: the plain shell" {
  brun 'echo "$PS1"; declare -p PROMPT_COMMAND 2>&1; alias | wc -l'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "${lines[0]}" = '\s-\v\$ ' ]
  [[ "${lines[1]}" == *"PROMPT_COMMAND: not found" ]]
  [ "$(echo "${lines[2]}" | tr -d ' ')" = 0 ]
  [ ! -e "$XDG_CACHE_HOME/oh-my-bash" ]
}

@test "removed: the package unlinked and its checkout gone, the plain shell" {
  stub_omb
  rm -rf "$XDG_DATA_HOME/omb" "$XDG_CONFIG_HOME/bash/10-lib/oh-my-bash.bash" "$XDG_CONFIG_HOME/oh-my-bash"
  brun 'echo "$PS1"; echo "${OSH-none}"'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "${lines[0]}" = '\s-\v\$ ' ]
  [ "${lines[1]}" = none ]
  [ ! -s "$OMB_LOG" ]
}

# --- install.sh, against a local repository ---------------------------------------------------

# A repository with commit c1 (and later c2), served bare from $T/remotes/omb.git
make_remote() {
  local w="$T/work/omb"
  git init -q -b master "$w"
  echo "omb 1" > "$w/file"
  git -C "$w" add -A && git -C "$w" -c user.name=t -c user.email=t@t commit -q -m c1
  mkdir -p "$T/remotes"
  git clone -q --bare "$w" "$T/remotes/omb.git"
}
advance_remote() {
  local w="$T/work/omb"
  echo "omb 2" > "$w/file"
  git -C "$w" -c user.name=t -c user.email=t@t commit -q -am c2
  git -C "$w" push -q "$T/remotes/omb.git" master
}
head_of() { git -C "$T/work/omb" rev-parse HEAD; }

# The package's install.sh, copied beside a pins file of the test's own; sourced in bash with
# ppm's helpers stubbed
install_env() {
  mkdir -p "$T/pkg"
  cp "$PKG/install.sh" "$T/pkg/install.sh"
  make_remote
  write_pins
}
write_pins() {
  printf '# test pins\n.  file://%s  %s\n' "$T/remotes/omb.git" "$(head_of)" > "$T/pkg/pins"
}
hook() {
  run bash -c 'ppm_fail() { echo "FAIL: $*"; return 1; }; debug() { :; }
    source "$1/install.sh"; "$2"' _ "$T/pkg" "$1"
}
at() { git -C "$XDG_DATA_HOME/omb" rev-parse HEAD; }

@test "install.sh: post_install checks the pin out, detached, and a second run does nothing" {
  install_env
  hook post_install
  [ "$status" -eq 0 ]
  [ "$(cat "$XDG_DATA_HOME/omb/file")" = "omb 1" ]
  [ "$(at)" = "$(head_of)" ]
  run git -C "$XDG_DATA_HOME/omb" symbolic-ref -q HEAD
  [ "$status" -ne 0 ]
  hook post_install
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "install.sh: a moved pin is fetched and checked out" {
  install_env
  hook post_install
  [ "$status" -eq 0 ]
  local old; old=$(head_of)
  advance_remote
  write_pins
  [ "$(head_of)" != "$old" ]
  hook post_install
  [ "$status" -eq 0 ]
  [ "$(at)" = "$(head_of)" ]
  [ "$(cat "$XDG_DATA_HOME/omb/file")" = "omb 2" ]
}

@test "install.sh: something in the way that is not a checkout is said, not overwritten" {
  install_env
  mkdir -p "$XDG_DATA_HOME/omb" && echo mine > "$XDG_DATA_HOME/omb/keep"
  hook post_install
  [ "$status" -ne 0 ]
  [[ "$output" == *"FAIL: $XDG_DATA_HOME/omb is there and is not a git checkout"* ]]
  [ "$(cat "$XDG_DATA_HOME/omb/keep")" = mine ]
}

@test "install.sh: post_remove removes the checkout and its cache, nothing else" {
  install_env
  hook post_install
  mkdir -p "$XDG_CACHE_HOME/oh-my-bash" "$XDG_CACHE_HOME/bash/completions"
  touch "$HOME/.bash_history" "$XDG_CACHE_HOME/bash/completions/x"
  hook post_remove
  [ "$status" -eq 0 ]
  [ ! -e "$XDG_DATA_HOME/omb" ]
  [ ! -e "$XDG_CACHE_HOME/oh-my-bash" ]
  [ -f "$XDG_CACHE_HOME/bash/completions/x" ]
  [ -f "$HOME/.bash_history" ]
}

@test "the package's pins: one checkout, oh-my-bash over https, a full commit id" {
  run grep -vE '^(#|$)' "$PKG/pins"
  [ "${#lines[@]}" -eq 1 ]
  [[ "${lines[0]}" =~ ^\.\ +https://github\.com/ohmybash/oh-my-bash\.git\ +[0-9a-f]{40}$ ]]
}

@test "a content package's theme, plugins and aliases (00-env) are kept; removed, the defaults are back" {
  stub_omb
  brun "true"
  grep -q "^sourced theme=font plugins=git bashmarks aliases=general " "$OMB_LOG"
  : > "$OMB_LOG"
  mkdir -p "$XDG_CONFIG_HOME/bash/00-env"
  printf 'OSH_THEME=agnoster\nplugins=(git kubectl)\naliases=(ls)\n' > "$XDG_CONFIG_HOME/bash/00-env/20-me.bash"
  brun "true"
  grep -q "^sourced theme=agnoster plugins=git kubectl aliases=ls " "$OMB_LOG"
  rm "$XDG_CONFIG_HOME/bash/00-env/20-me.bash"
  : > "$OMB_LOG"
  brun "true"
  grep -q "^sourced theme=font plugins=git bashmarks aliases=general " "$OMB_LOG"
}


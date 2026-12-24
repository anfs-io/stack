#!/usr/bin/env bats
# anfs/reference-oh-my-zsh over anfs/oh-my-zsh: its theme and plugins are the ones oh-my-zsh gets,
# removed oh-my-zsh's own are back; its instant prompt. oh-my-zsh is a local stub (no network).
# Run: bats packages/reference-oh-my-zsh/tests </dev/null

load ../../zsh/tests/helper

setup() {
  zsh_home
  link_pkg "$STACK/packages/zsh" 3>/dev/null
  link_pkg "$STACK/packages/oh-my-zsh" 3>/dev/null
  link_pkg "$STACK/packages/reference-oh-my-zsh" 3>/dev/null
  OMZ_LOG="$T/omz.log"
  : > "$OMZ_LOG"
  mkdir -p "$XDG_DATA_HOME/omz"
  # the stub records what it was given; p10k.zsh is left out (it needs the real theme)
  printf 'print -r -- "sourced theme=$ZSH_THEME plugins=$plugins" >> %s\n' "$OMZ_LOG" > "$XDG_DATA_HOME/omz/oh-my-zsh.sh"
  rm "$ZDOTDIR/30-ui/p10k.zsh"
}

@test "the reference's theme and plugins are oh-my-zsh's; removed, oh-my-zsh's own again" {
  zrun 'true'
  [ "$status" -eq 0 ]
  grep -qx "sourced theme=powerlevel10k/powerlevel10k plugins=ansible aws debian docker docker-compose gem git helm kubectl nmap python rails ruby ssh" "$OMZ_LOG"
  rm "$ZDOTDIR/00-env/reference-oh-my-zsh.zsh" "$ZDOTDIR/.early.zsh"
  : > "$OMZ_LOG"
  zrun 'true'
  grep -qx "sourced theme=robbyrussell plugins=git" "$OMZ_LOG"
}

@test ".early.zsh (the instant prompt) sources p10k's cache when there is one, and does nothing without" {
  zrun 'print ok'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  mkdir -p "$XDG_CACHE_HOME"
  echo 'print instant-prompt-ran' > "$XDG_CACHE_HOME/p10k-instant-prompt-${USER:-test}.zsh"
  zrun 'print ok'
  [ "${lines[0]}" = instant-prompt-ran ]
  [ "${lines[1]}" = ok ]
}

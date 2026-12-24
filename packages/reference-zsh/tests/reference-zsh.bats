#!/usr/bin/env bats
# anfs/reference-zsh over anfs/zsh (anfs-k0ski): vi keys and its helpers; removed, anfs/zsh's emacs
# keys again. zsh -i in a temp HOME (anfs/zsh's test helper).
#   bats packages/reference-zsh/tests </dev/null

load ../../zsh/tests/helper

setup() {
  zsh_home
  link_pkg "$STACK/packages/zsh" 3>/dev/null
  link_pkg "$STACK/packages/reference-zsh" 3>/dev/null
}

@test "vi keys, ag, zconf and lcd; removed, the emacs keys" {
  zrun 'bindkey -lL main; whence -w ag zconf lcd'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "${lines[0]}" = "bindkey -A viins main" ]
  [ "${lines[1]}" = "ag: function" ]
  rm "$ZDOTDIR/30-ui/reference.zsh"
  zrun 'bindkey -lL main; whence -w ag'
  [ "${lines[0]}" = "bindkey -A emacs main" ]
  [ "${lines[1]}" = "ag: none" ]
}

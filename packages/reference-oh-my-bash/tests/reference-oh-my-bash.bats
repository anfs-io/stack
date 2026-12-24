#!/usr/bin/env bats
# anfs/reference-oh-my-bash over anfs/oh-my-bash (anfs-k0ski): its theme, plugins and aliases are
# the ones oh-my-bash gets; removed, oh-my-bash's own. oh-my-bash is a local stub (no network).
#   bats packages/reference-oh-my-bash/tests </dev/null

load ../../zsh/tests/helper

setup() {
  zsh_home
  "$BASH_BIN" -c '[ "${BASH_VERSINFO[0]}${BASH_VERSINFO[1]}" -ge 52 ]' || skip "$BASH_BIN is older than 5.2"
  link_pkg "$STACK/packages/bash" 3>/dev/null
  link_pkg "$STACK/packages/oh-my-bash" 3>/dev/null
  link_pkg "$STACK/packages/reference-oh-my-bash" 3>/dev/null
  OMB_LOG="$T/omb.log"
  mkdir -p "$XDG_DATA_HOME/omb"
  printf 'echo "sourced theme=$OSH_THEME plugins=${plugins[*]} aliases=${aliases[*]}" >> %s\n' "$OMB_LOG" > "$XDG_DATA_HOME/omb/oh-my-bash.sh"
}

@test "the reference's theme, plugins and aliases; removed, oh-my-bash's own" {
  brun 'true'
  grep -qx "sourced theme=powerbash10k plugins=git ansible kubectl aliases=ls" "$OMB_LOG"
  rm "$XDG_CONFIG_HOME/bash/00-env/reference-oh-my-bash.bash"
  : > "$OMB_LOG"
  brun 'true'
  grep -qx "sourced theme=font plugins=git bashmarks aliases=general" "$OMB_LOG"
}

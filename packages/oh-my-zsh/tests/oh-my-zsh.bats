#!/usr/bin/env bats
# anfs/oh-my-zsh on anfs/zsh: the loading snippet against a local stub of oh-my-zsh (no network),
# removing it, and install.sh's pinned checkouts against local bare repositories.
# Run: bats packages/oh-my-zsh/tests </dev/null

load ../../zsh/tests/helper

PKG="$STACK/packages/oh-my-zsh"

setup() {
  zsh_home
  link_pkg "$STACK/packages/zsh" 3>/dev/null
  link_pkg "$PKG" 3>/dev/null
  count_compinit
  OMZ_LOG="$T/omz.log"
  : > "$OMZ_LOG"
}

# A stand-in for oh-my-zsh.sh: records that it was sourced and what it was given, runs compinit as
# oh-my-zsh does (its plugins' directories on fpath first), and sets a prompt as its theme would
stub_omz() {
  mkdir -p "$XDG_DATA_HOME/omz/plugins/fake"
  printf '#compdef fakeplugin\ncompadd x\n' > "$XDG_DATA_HOME/omz/plugins/fake/_fakeplugin"
  cat > "$XDG_DATA_HOME/omz/oh-my-zsh.sh" <<Z
print -r -- "sourced theme=\$ZSH_THEME plugins=\$plugins cache=\$ZSH_CACHE_DIR dump=\$ZSH_COMPDUMP" >> $OMZ_LOG
zstyle -s ':omz:update' mode _m && print -r -- "update=\$_m" >> $OMZ_LOG
(( \${fpath[(Ie)\$PPM_FPATH]} )) && print -r -- "ppm_fpath on fpath" >> $OMZ_LOG
fpath=(\$ZSH/plugins/fake \$fpath)
autoload -U compaudit compinit
compinit -i -d "\$ZSH_COMPDUMP"
alias gst='git status'
PROMPT='stub> '
Z
}

@test "oh-my-zsh is sourced once, from the snippet, with the theme, the plugins and its updater off" {
  stub_omz
  zrun 'print -r -- $ZSH; print -r -- $ZSH_PROMPT_OWNER; alias gst'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "${lines[0]}" = "$XDG_DATA_HOME/omz" ]
  [ "${lines[1]}" = oh-my-zsh ]
  [ "${lines[2]}" = "gst='git status'" ]
  [ "$(grep -c '^sourced' "$OMZ_LOG")" -eq 1 ]
  # oh-my-zsh's own defaults: a framework package (anfs-k0ski)
  grep -qx "sourced theme=robbyrussell plugins=git cache=$XDG_CACHE_HOME/oh-my-zsh dump=$XDG_CACHE_HOME/oh-my-zsh/zcompdump-.*" "$OMZ_LOG"
  grep -qx 'update=disabled' "$OMZ_LOG"
  grep -qx 'ppm_fpath on fpath' "$OMZ_LOG"
}

@test "a content package's theme and plugins, set in the 00-env band, are the ones oh-my-zsh gets" {
  stub_omz
  mkdir -p "$ZDOTDIR/00-env"
  printf 'ZSH_THEME="powerlevel10k/powerlevel10k"\nplugins=(git docker)\n' > "$ZDOTDIR/00-env/20-me.zsh"
  zrun 'print -r -- $ZSH_PROMPT_OWNER'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  grep -qx "sourced theme=powerlevel10k/powerlevel10k plugins=git docker cache=.*" "$OMZ_LOG"
  # an empty theme: anfs/zsh's own prompt stays
  printf 'ZSH_THEME=""\n' > "$ZDOTDIR/00-env/20-me.zsh"
  : > "$OMZ_LOG"
  zrun 'print -r -- "owner=$ZSH_PROMPT_OWNER"'
  [ "$output" = "owner=zsh" ]
  grep -qx "sourced theme= plugins=git cache=.*" "$OMZ_LOG"
}

@test "removing the content package gives oh-my-zsh's defaults back" {
  stub_omz
  mkdir -p "$ZDOTDIR/00-env"
  printf 'ZSH_THEME="agnoster"\n' > "$ZDOTDIR/00-env/20-me.zsh"
  zrun 'true'
  grep -qx "sourced theme=agnoster plugins=git cache=.*" "$OMZ_LOG"
  rm "$ZDOTDIR/00-env/20-me.zsh"
  : > "$OMZ_LOG"
  zrun 'true'
  grep -qx "sourced theme=robbyrussell plugins=git cache=.*" "$OMZ_LOG"
}

@test "an alias oh-my-zsh also defines is ours: sh/20-tools/ loads after zsh/10-lib/ (band-major)" {
  [ -d "$CORE/packages/core" ] || skip "no core checkout at $CORE (ANFS_TEST_CORE)"
  stub_omz
  # oh-my-zsh's git plugin has its own gmv and gpl; anfs/reference-git's reference-git.sh defines both
  printf "alias gmv='git mv -v'\nalias gpl='git pull --rebase'\n" >> "$XDG_DATA_HOME/omz/oh-my-zsh.sh"
  link_pkg "$CORE/packages/core" 3>/dev/null
  link_pkg "$STACK/packages/git" 3>/dev/null
  link_pkg "$STACK/packages/reference-git" 3>/dev/null
  # and anfs/rails frees oh-my-zsh's rails plugin's rp and rs
  printf "alias rp='rails plugin'\nalias rs='rails server'\n" >> "$XDG_DATA_HOME/omz/oh-my-zsh.sh"
  link_pkg "$STACK/packages/rails" 3>/dev/null
  zrun 'alias gmv gpl gst; alias rp rs || print -r -- "rp rs unaliased"'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "${lines[0]}" = "gmv='git mv'" ]
  [ "${lines[1]}" = "gpl='git pull'" ]
  [ "${lines[2]}" = "gst='git status'" ]
  [ "${lines[3]}" = "rp rs unaliased" ]
}

@test "compinit is not run twice: oh-my-zsh's, and .zshrc's is skipped" {
  stub_omz
  zrun 'print -r -- $_comps[fakeplugin] $_comps[git]'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$(compinit_runs)" -eq 1 ]
  grep -qx "compinit -i -d $XDG_CACHE_HOME/oh-my-zsh/zcompdump-.*" "$COMPINIT_LOG"
  [ "$output" = "_fakeplugin _git" ]
}

@test "zsrc does not load oh-my-zsh again" {
  stub_omz
  zrun 'zsrc && print ok'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$output" = ok ]
  [ "$(grep -c '^sourced' "$OMZ_LOG")" -eq 1 ]
}

@test "the plain prompt is not set when the theme brings one" {
  stub_omz
  zrun 'print -r -- $PROMPT; (( $+functions[_zsh_prompt_precmd] )) && print plain-prompt-loaded; print -rl -- $precmd_functions'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = 'stub> ' ]
  [[ "$output" != *plain-prompt-loaded* ]]
  [[ "$output" != *_zsh_prompt_precmd* ]]
}

@test "removed (no checkout), the snippet still linked: the plain shell" {
  zrun 'print -r -- $ZSH_PROMPT_OWNER; print -r -- $PROMPT'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "${lines[0]}" = zsh ]
  [ "${lines[1]}" = '%F{blue}%~%f %(?..%F{red}%?%f )%# ' ]
  [ "$(compinit_runs)" -eq 1 ]
  grep -qx "compinit -i -d $XDG_CACHE_HOME/zsh/zcompdump-.*" "$COMPINIT_LOG"
}

@test "removed: the package unlinked and its checkout gone, the plain shell" {
  stub_omz
  rm -rf "$XDG_DATA_HOME/omz" "$ZDOTDIR/10-lib/oh-my-zsh.zsh"
  zrun 'print -r -- $ZSH_PROMPT_OWNER; alias lsar'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "${lines[0]}" = zsh ]
  [ "${lines[1]}" = "lsar='lsa -R'" ]
  [ "$(compinit_runs)" -eq 1 ]
}

# --- install.sh, against local repositories --------------------------------------------------

# A repository with commits c1 (and later c2), served bare from $T/remotes/<name>.git
make_remote() {
  local name="$1" w="$T/work/$1"
  git init -q -b main "$w"
  # oh-my-zsh keeps custom/ out of its git, as the real one does
  [ "$name" != omz ] || echo 'custom/*' > "$w/.gitignore"
  echo "$name 1" > "$w/file"
  git -C "$w" add -A && git -C "$w" -c user.name=t -c user.email=t@t commit -q -m c1
  git clone -q --bare "$w" "$T/remotes/$name.git"
}
advance_remote() {
  local name="$1" w="$T/work/$1"
  echo "$name 2" > "$w/file"
  git -C "$w" -c user.name=t -c user.email=t@t commit -q -am c2
  git -C "$w" push -q "$T/remotes/$name.git" main
}
head_of() { git -C "$T/work/$1" rev-parse HEAD; }

# The package's install.sh, copied beside a pins file of the test's own; sourced in bash with
# ppm's helpers stubbed
install_env() {
  mkdir -p "$T/pkg" "$T/remotes"
  cp "$PKG/install.sh" "$T/pkg/install.sh"
  for r in omz p10k hss; do make_remote $r; done
  write_pins
}
write_pins() {
  cat > "$T/pkg/pins" <<P
# test pins
.                                            file://$T/remotes/omz.git   $(head_of omz)
custom/themes/powerlevel10k                  file://$T/remotes/p10k.git  $(head_of p10k)
custom/plugins/zsh-history-substring-search  file://$T/remotes/hss.git   $(head_of hss)
P
}
hook() {
  run bash -c 'ppm_fail() { echo "FAIL: $*"; return 1; }; debug() { :; }
    source "$1/install.sh"; "$2"' _ "$T/pkg" "$1"
}
at() { git -C "$XDG_DATA_HOME/omz/$1" rev-parse HEAD; }

@test "install.sh: post_install checks each pin out, detached" {
  install_env
  hook post_install
  [ "$status" -eq 0 ]
  [ "$(cat "$XDG_DATA_HOME/omz/file")" = "omz 1" ]
  [ "$(at .)" = "$(head_of omz)" ]
  [ "$(at custom/themes/powerlevel10k)" = "$(head_of p10k)" ]
  [ "$(at custom/plugins/zsh-history-substring-search)" = "$(head_of hss)" ]
  run git -C "$XDG_DATA_HOME/omz" symbolic-ref -q HEAD
  [ "$status" -ne 0 ]
  # oh-my-zsh's own tree does not see the other two
  [ -z "$(git -C "$XDG_DATA_HOME/omz" status --porcelain)" ]
  # run again with nothing moved: nothing to do, no error
  hook post_install
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "install.sh: post_install removes the old completions directory, which would shadow \$PPM_FPATH" {
  install_env
  hook post_install
  mkdir -p "$XDG_DATA_HOME/omz/custom/completions"
  echo '#compdef anfs' > "$XDG_DATA_HOME/omz/custom/completions/_anfs"
  hook post_install
  [ "$status" -eq 0 ]
  [ ! -e "$XDG_DATA_HOME/omz/custom/completions" ]
  [ -d "$XDG_DATA_HOME/omz/custom/themes/powerlevel10k/.git" ]
}

@test "install.sh: a moved pin moves the checkout (fetched), the others stay" {
  install_env
  hook post_install
  [ "$status" -eq 0 ]
  local old_p10k; old_p10k=$(head_of p10k)
  advance_remote omz
  write_pins
  sed -i.bak "s|$(head_of p10k)|$old_p10k|" "$T/pkg/pins"
  hook post_install
  [ "$status" -eq 0 ]
  [ "$(at .)" = "$(head_of omz)" ]
  [ "$(cat "$XDG_DATA_HOME/omz/file")" = "omz 2" ]
  [ "$(at custom/themes/powerlevel10k)" = "$old_p10k" ]
}

@test "install.sh: something in the way that is not a checkout is said, not overwritten" {
  install_env
  mkdir -p "$XDG_DATA_HOME/omz" && echo mine > "$XDG_DATA_HOME/omz/keep"
  hook post_install
  [ "$status" -ne 0 ]
  [[ "$output" == *"FAIL: $XDG_DATA_HOME/omz is there and is not a git checkout"* ]]
  [ "$(cat "$XDG_DATA_HOME/omz/keep")" = mine ]
}

@test "install.sh: post_remove removes the checkout and the caches, nothing else" {
  install_env
  hook post_install
  mkdir -p "$XDG_CACHE_HOME/oh-my-zsh" "$XDG_DATA_HOME/zsh/completions" "$XDG_STATE_HOME/zsh"
  touch "$XDG_CACHE_HOME/p10k-instant-prompt-x.zsh" "$XDG_CACHE_HOME/p10k-dump-x.zsh" "$XDG_STATE_HOME/zsh/history"
  hook post_remove
  [ "$status" -eq 0 ]
  [ ! -e "$XDG_DATA_HOME/omz" ]
  [ ! -e "$XDG_CACHE_HOME/oh-my-zsh" ]
  [ -z "$(ls "$XDG_CACHE_HOME" | grep p10k || true)" ]
  [ -d "$XDG_DATA_HOME/zsh/completions" ]
  [ -f "$XDG_STATE_HOME/zsh/history" ]
}

@test "the package's pins: three checkouts, https, full commit ids" {
  run grep -vE '^(#|$)' "$PKG/pins"
  [ "${#lines[@]}" -eq 3 ]
  [[ "${lines[0]}" =~ ^\.\ +https://github\.com/ohmyzsh/ohmyzsh\.git\ +[0-9a-f]{40}$ ]]
  [[ "${lines[1]}" =~ ^custom/themes/powerlevel10k\ +https://[^\ ]+\ +[0-9a-f]{40}$ ]]
  [[ "${lines[2]}" =~ ^custom/plugins/zsh-history-substring-search\ +https://[^\ ]+\ +[0-9a-f]{40}$ ]]
}

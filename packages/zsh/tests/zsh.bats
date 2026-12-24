#!/usr/bin/env bats
# anfs/zsh with no framework: .zshrc and its band snippets in a temp HOME, zsh -i run there.
# Run: bats packages/zsh/tests </dev/null

load helper

setup() {
  zsh_home
  link_pkg "$STACK/packages/zsh" 3>/dev/null
  count_compinit
}

@test "plain zsh starts with no error or warning" {
  zrun 'print ok'
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
  [ -z "$stderr" ]
}

@test "compinit runs once, with its dump in XDG cache" {
  zrun 'print ok'
  [ "$status" -eq 0 ]
  [ "$(compinit_runs)" -eq 1 ]
  grep -qx "compinit -i -d $XDG_CACHE_HOME/zsh/zcompdump-.*" "$COMPINIT_LOG"
  ls "$XDG_CACHE_HOME"/zsh/zcompdump-*
}

@test "the completions directory is on fpath, in XDG data" {
  zrun 'print -r -- $PPM_FPATH; print -rl -- $fpath'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$XDG_DATA_HOME/zsh/completions" ]
  [[ " ${lines[*]:1} " == *" $XDG_DATA_HOME/zsh/completions "* ]]
  [ -d "$XDG_DATA_HOME/zsh/completions" ]
}

@test "anfs_complete (core) writes into the completions directory and the command completes in the same shell" {
  [ -d "$CORE/packages/core" ] || skip "no core checkout at $CORE (ANFS_TEST_CORE)"
  link_pkg "$CORE/packages/core" 3>/dev/null
  cat > "$STUB/mycmd" <<'SH'
#!/bin/sh
[ "$1 $2" = "completion zsh" ] || exit 1
printf '#compdef mycmd\ncompadd alpha beta\n'
SH
  chmod +x "$STUB/mycmd"
  tier_snippet sh 20-tools mycmd.sh <<'Z'
anfs_complete mycmd
compdef _mycmd othercmd
Z
  zrun 'print -r -- $_comps[mycmd] $_comps[othercmd]; whence -v _mycmd'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ -s "$XDG_DATA_HOME/zsh/completions/_mycmd" ]
  [ "${lines[0]}" = "_mycmd _mycmd" ]
  [[ "${lines[1]}" == "_mycmd is an autoload shell function"* ]]
  [ "$(compinit_runs)" -eq 1 ]
}

@test "ANFS_SHELL is zsh, and not exported" {
  zrun 'print -r -- $ANFS_SHELL; env | grep -c "^ANFS_SHELL=" || true'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = zsh ]
  [ "${lines[1]}" = 0 ]
}

@test "the bands load band-major: sh/ then zsh/ in each band, band by band" {
  tier_snippet sh 10-lib a.sh <<<'order+=(sh/10-lib)'
  tier_snippet zsh 10-lib b.zsh <<<'order+=(zsh/10-lib)'
  tier_snippet sh 20-tools c.sh <<<'order+=(sh/20-tools)'
  tier_snippet zsh 00-env d.zsh <<<'order+=(zsh/00-env)'
  tier_snippet sh 00-env e.sh <<<'typeset -ga order; order+=(sh/00-env)'
  tier_snippet zsh 30-ui f.zsh <<<'order+=(zsh/30-ui)'
  # not in a band: never loaded
  tier_snippet sh . top.sh <<<'order+=(top)'
  zrun 'print -r -- $order'
  [ "$status" -eq 0 ]
  [ "$output" = "sh/00-env zsh/00-env sh/10-lib zsh/10-lib sh/20-tools zsh/30-ui" ]
  # zsrc reloads in the same order
  zrun 'order=(); zsrc; print -r -- $order'
  [ "$output" = "sh/00-env zsh/00-env sh/10-lib zsh/10-lib sh/20-tools zsh/30-ui" ]
}

@test "zsrc reloads every snippet and runs compinit again, without error" {
  zrun 'zsrc && print ok'
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
  [ -z "$stderr" ]
  [ "$(compinit_runs)" -eq 2 ]
}

@test "history goes to the XDG state file, the file zsh wrote before copied there once" {
  mkdir -p "$ZDOTDIR"
  echo ': 1700000000:0;echo old-entry' > "$ZDOTDIR/.zsh_history"
  zrun 'print -r -- $HISTFILE $HISTSIZE $SAVEHIST; [[ -o share_history && -o extended_history && -o hist_ignore_dups ]] && print opts'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$XDG_STATE_HOME/zsh/history 50000 10000" ]
  [ "${lines[1]}" = opts ]
  grep -q 'old-entry' "$XDG_STATE_HOME/zsh/history"
  # the old file is kept as it was
  [ "$(cat "$ZDOTDIR/.zsh_history")" = ': 1700000000:0;echo old-entry' ]
  # a command typed in an interactive shell is written to the state file
  printf 'echo hist-marker\nexit\n' | env -i HOME="$HOME" TERM=dumb PATH=/usr/bin:/bin \
    HOMEBREW_PREFIX="$T/no-homebrew" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" XDG_DATA_HOME="$XDG_DATA_HOME" \
    XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CACHE_HOME="$XDG_CACHE_HOME" ZDOTDIR="$ZDOTDIR" \
    ANFS_LIB="$TEST_ANFS_LIB" timeout 30 "$ZSH_BIN" -i >/dev/null 2>&1
  grep -q ';echo hist-marker$' "$XDG_STATE_HOME/zsh/history"
  grep -q 'old-entry' "$XDG_STATE_HOME/zsh/history"
  ! grep -q 'hist-marker' "$ZDOTDIR/.zsh_history"
}

@test "lsar lists recursively with no framework" {
  mkdir -p "$T/tree/sub" && touch "$T/tree/sub/leaf"
  zrun "cd '$T/tree' && lsar"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [[ "$output" == *"sub:"* && "$output" == *leaf* ]]
}

@test "options and keys a framework used to set are set" {
  zrun 'setopt | grep -qx autocd && setopt | grep -qx interactivecomments && print opts
bindkey -M viins "^[[A"; bindkey -M vicmd "^[[B"; bindkey -lL main
whence -w add-zsh-hook'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = opts ]
  [ "${lines[1]}" = '"^[[A" up-line-or-beginning-search' ]
  [ "${lines[2]}" = '"^[[B" down-line-or-beginning-search' ]
  # stock zsh's keymap: vi keys are a person's choice, in a package of theirs (anfs-k0ski)
  [ "${lines[3]}" = 'bindkey -A emacs main' ]
  [ "${lines[4]}" = 'add-zsh-hook: function' ]
}

@test "a person's band file changes the shell (vi keys); gone, the shell is anfs/zsh's again" {
  mkdir -p "$T/pkg"
  printf 'bindkey -v\n' > "$T/pkg/20-me.zsh"
  ln -s "$T/pkg/20-me.zsh" "$ZDOTDIR/30-ui/20-me.zsh"
  zrun 'bindkey -lL main'
  [ "$status" -eq 0 ]
  [ "$output" = 'bindkey -A viins main' ]
  rm "$ZDOTDIR/30-ui/20-me.zsh"
  zrun 'bindkey -lL main'
  [ "$output" = 'bindkey -A emacs main' ]
}

@test "the plain prompt is set: directory, and the git branch in a repository" {
  git init -q -b plain-branch "$T/repo"
  zrun "print -r -- \$ZSH_PROMPT_OWNER; print -r -- \$PROMPT; cd '$T/repo' && _zsh_prompt_precmd && print -r -- \$PROMPT"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "${lines[0]}" = zsh ]
  [ "${lines[1]}" = '%F{blue}%~%f %(?..%F{red}%?%f )%# ' ]
  [ "${lines[2]}" = '%F{blue}%~%f %F{magenta}plain-branch%f %(?..%F{red}%?%f )%# ' ]
}

@test "a branch name in the prompt is not expanded" {
  git init -q -b 'x%F{red}$HOME' "$T/repo"
  zrun "cd '$T/repo' && _zsh_prompt_precmd && print -r -- \$PROMPT; print -rP -- \$PROMPT"
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == *'%F{magenta}x%%F{red}$HOME%f'* ]]
  [[ "${lines[1]}" == *'x%F{red}$HOME'* ]]
}

@test "the early hook: ~/.config/zsh/.early.zsh, when a package ships one, runs before every band" {
  zrun 'print ok'
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
  mkdir -p "$ZDOTDIR/00-env"
  print_order='print -r -- "early"'
  printf '%s\n' "$print_order" > "$ZDOTDIR/.early.zsh"
  printf 'print -r -- band\n' > "$ZDOTDIR/00-env/zz-order.zsh"
  zrun 'print ok'
  [ "${lines[0]}" = early ]
  [ "${lines[1]}" = band ]
  [ "${lines[2]}" = ok ]
}

# zsh <flags> -c <script> as a login shell starts: no ZDOTDIR (~/.zshenv sets it) and no
# HOMEBREW_PREFIX, stdin from /dev/null; $output and $lines stdout, $stderr stderr
login_run() {
  local flags=$1 errf="$BATS_TEST_TMPDIR/stderr"
  status=0
  output=$(env -i HOME="$HOME" USER="${USER:-test}" LOGNAME="${USER:-test}" TERM=dumb LANG=C.UTF-8 \
    PATH="$STUB:/usr/bin:/bin:/usr/sbin:/sbin" ANFS_LIB="$TEST_ANFS_LIB" COMPINIT_LOG="$COMPINIT_LOG" \
    timeout 30 "$ZSH_BIN" "$flags" -c "$2" </dev/null 2>"$errf") || status=$?
  stderr=$(cat "$errf")
  lines=()
  while IFS= read -r l; do lines+=("$l"); done <<< "$output"
}

# anfs at ~/.local/bin, as core's prints its shell init (the loader from ANFS_LIB); brew at
# $T/brew (the rcs copied, .base.zsh's prefixes pointed there); a file in 00-env and in 20-tools
login_home() {
  mkdir -p "$HOME/.local/bin" "$T/brew/bin"
  printf '#!/bin/sh\n[ "$1 $2" = "shell init" ] || exit 1\necho ". \\"\\$ANFS_LIB/shell.sh\\" && anfs_shell_load \\"\\$XDG_CONFIG_HOME\\" $3"\n' > "$HOME/.local/bin/anfs"
  printf '#!/bin/sh\necho yq\n' > "$T/brew/bin/yq"
  printf '#!/bin/sh\necho "export HOMEBREW_PREFIX=%s; export PATH=%s/bin:\\$PATH"\n' "$T/brew" "$T/brew" > "$T/brew/bin/brew"
  chmod +x "$HOME/.local/bin/anfs" "$T/brew/bin/yq" "$T/brew/bin/brew"
  # copies, not links: the rcs source the .base.zsh beside their real path
  local f
  for f in .zshrc .zprofile .base.zsh; do
    sed "s|/opt/homebrew /home/linuxbrew/.linuxbrew|$T/brew|" "$STACK/packages/zsh/home/.config/zsh/$f" > "$T/$f"
    rm "$ZDOTDIR/$f" && cp "$T/$f" "$ZDOTDIR/$f"
  done
  tier_snippet sh 00-env e.sh <<<'export T_ENV=env; print -r -- "env $$" >> "$HOME/env.log"'
  tier_snippet sh 20-tools t.sh <<<'export T_TOOLS=tools'
}

@test "a login shell that is not interactive gets the environment: ~/.local/bin first, brew, XDG, the 00-env band (anfs-ugcc)" {
  login_home
  login_run -l 'command -v anfs; command -v yq; echo "$XDG_STATE_HOME"; echo "${T_ENV:-none} ${T_TOOLS:-none}"; echo "${PATH%%:*}"; echo $ZDOTDIR'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "${lines[0]}" = "$HOME/.local/bin/anfs" ]
  [ "${lines[1]}" = "$T/brew/bin/yq" ]
  [ "${lines[2]}" = "$HOME/.local/state" ]
  # the interactive rest (tools, completion, the prompt) is not loaded
  [ "${lines[3]}" = "env none" ]
  # after /etc/zprofile (macOS's path_helper puts /etc/paths first): ~/.local/bin is first again
  [ "${lines[4]}" = "$HOME/.local/bin" ]
  [ "${lines[5]}" = "$HOME/.config/zsh" ]
  [ "$(compinit_runs)" = 0 ]
}

@test "an interactive login shell loads every band once, after the early hook" {
  login_home
  printf 'print -r -- early\n' > "$ZDOTDIR/.early.zsh"
  login_run -il 'echo "${T_ENV:-none} ${T_TOOLS:-none}"; echo "${PATH%%:*}"'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = early ]
  [ "${lines[1]}" = "env tools" ]
  [ "${lines[2]}" = "$HOME/.local/bin" ]
  [ "$(wc -l < "$HOME/env.log" | tr -d ' ')" = 1 ]
  [ "$(compinit_runs)" = 1 ]
}

@test "a .zshrc whose .base.zsh is not linked yet (a source updated before the reinstall) still loads it" {
  rm "$ZDOTDIR/.base.zsh"
  zrun 'print -r -- "$XDG_STATE_HOME"'
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "$output" = "$HOME/.local/state" ]
}

@test "anfs/zsh's code names no framework (comments may)" {
  run bash -c "grep -rniE 'omz|oh-my-zsh|p10k|powerlevel|ZSH_THEME|plugins=|\\\$ZSH\\b' \
    '$STACK/packages/zsh/home' '$STACK/packages/zsh/install.sh' | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#'"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

# Every shipped snippet of the four sources, in both shells, with and without the tools: bash's
# portable.bats (packages/bash/tests).

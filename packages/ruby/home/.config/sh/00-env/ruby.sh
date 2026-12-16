# ruby.sh (stack/ruby), the env band: every shell, `bash -lc` and agents' included (stack/bash's
# ~/.bashrc stops after 00-env for a non-interactive shell). Helpers are 20-tools/ruby.sh's.

export RUBY_LOCAL_GEMS_HOME="$XDG_DATA_HOME/gems"

# Single bin dir from bundle install
ensure_path "$RUBY_LOCAL_GEMS_HOME/bin"

# RUBYLIB: every local gem's lib/ dir, then ~/.local/lib/ruby, then whatever else was inherited.
# Rebuilt on every shell start (dropping inherited gem entries) so gems linked since the parent
# shell started show up, and gems unlinked since are gone.
_ruby_rubylib() {
  # zsh aborts on a glob with no match; bash leaves it literal, which the -d test skips
  [ -n "${ZSH_VERSION:-}" ] && setopt local_options null_glob
  local libs="" rest="${RUBYLIB:-}" entry dir
  for dir in "$RUBY_LOCAL_GEMS_HOME"/*/lib; do
    [ -d "$dir" ] && libs="${libs:+$libs:}$dir"
  done
  libs="${libs:+$libs:}$LIB_DIR/ruby"
  while [ -n "$rest" ]; do
    entry="${rest%%:*}"
    case "$rest" in *:*) rest="${rest#*:}" ;; *) rest="" ;; esac
    case "$entry" in
      ""|"$LIB_DIR/ruby"|"$RUBY_LOCAL_GEMS_HOME"/*) ;;
      *) libs="$libs:$entry" ;;
    esac
  done
  export RUBYLIB="$libs"
}
_ruby_rubylib
unset -f _ruby_rubylib

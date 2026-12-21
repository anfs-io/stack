# ruby.sh — gem-local's completion and helpers (stack/ruby), in either shell.

# The environment (RUBY_LOCAL_GEMS_HOME, its bin on PATH, RUBYLIB) is 00-env/ruby.sh's.

anfs_complete gem-local

# Wrapper to handle `local-gems cd` since subshells can't change parent directory
gem-local() {
  if [[ "${1:-}" == "cd" ]]; then
    shift
    local dir
    dir=$(command gem-local path "$@") || return $?
    builtin cd "$dir"
  else
    command gem-local "$@"
  fi
}

# bu - bundle
alias bua="bundle add"

bucd() {
  if [[ -z "$1" ]]; then
    echo "Usage: bucd <gem-name> [subpath]"
    return 1
  fi

  local gem_path
  gem_path=$(bundle show "$1" 2>/dev/null)

  if [[ -z "$gem_path" || ! -d "$gem_path" ]]; then
    echo "Error: Could not find gem '$1' in current bundle."
    return 1
  fi

  local target_path="$gem_path"
  if [[ -n "$2" ]]; then
    target_path="$gem_path/$2"
  fi

  if [[ -d "$target_path" ]]; then
    cd "$target_path" || return 1
  else
    echo "Error: Path '$target_path' does not exist."
    return 1
  fi
}

alias buf="bundle fund"

bug() {
  bundle gem --git --mit --test=minitest --no-ci --linter=rubocop --coc --no-changelog "$1"
  rm -rf "$1/.git"
}

alias bui="bundle install"

# ru - rubocop
# Auto fix the current dir (default) or the path passed in
rua() {
  rubocop -A "${1:-.}"
}

alias rmlsp='find . -type d -name .ruby-lsp -prune -exec rm -rf {} +'

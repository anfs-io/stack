# git

# --- anfs onboard (the contract: core/ppm's lib/ppm/onboard.sh) ---------------------------------
#   identity   your git name and email
#   github     sign in with gh, and put your ssh key (the key step's, when there is one) on your account
#              (--github yes|no). The sign-in needs a browser: with no terminal it is skipped and
#              says what to run (a next: line), so `anfs onboard -y` unattended goes on past it.
#   publish    your git config into your own repo, and that repo onto GitHub when asked (--repo new)
#              (--publish yes|no)

# gh's token as the shell's gh gets it (stack/fnox's fnox_wrap): GH_TOKEN through fnox's generated
# global config, which stack/fnox's fnox.sh writes first when no shell has run it yet (onboarding)
_git_gh_env() {
  local fnox_sh="$XDG_CONFIG_HOME/sh/20-tools/fnox.sh" token
  [[ -z "${GH_TOKEN:-}" && -f "$fnox_sh" ]] && command -v fnox >/dev/null 2>&1 || return 0
  # fnox.sh writes the generated config and points fnox at it; without ANFS_SHELL it activates nothing
  token=$(ANFS_SHELL='' "${BASH:-bash}" --norc --noprofile -c \
    '. "$1" && exec fnox --if-missing error get GH_TOKEN' _ "$fnox_sh" 2>/dev/null) && [[ -n "$token" ]] || return 0
  export GH_TOKEN="$token"
}

_git_gh_authed() {
  gh auth status >/dev/null 2>&1 && return 0
  _git_gh_env
  [[ -n "${GH_TOKEN:-}" ]] && gh auth status >/dev/null 2>&1
}

_git_gh_has_key() {
  local blob keys
  blob=$(awk '{print $2}' <<< "$1")
  keys=$(gh ssh-key list 2>/dev/null || true)
  grep -qF -- "$blob" <<< "$keys"
}

_git_fingerprint() { ssh-keygen -lf /dev/stdin <<< "$1" 2>/dev/null | awk '{print $2}'; }

# A confirm question's answer (--<opt> yes|no, asked by the walk before the step runs); when
# nobody answered it, the step proposes <what> itself (yes under -y; no terminal: refused)
_git_yes() {
  case "$(onboard_opt "$1")" in
    yes) return 0 ;;
    no) return 1 ;;
  esac
  onboard_propose "$2"
}

# What to run next, said once the walk is over (ppm's onboard_next, ppm 0.7.2; the fact before it)
_git_next() {
  if declare -F onboard_next >/dev/null; then onboard_next "$1"; else onboard_set _next "$1"; fi
}

onboard_identity_detect() {
  local name email want_name want_email
  name=$(git config --global user.name 2>/dev/null || true)
  email=$(git config --global user.email 2>/dev/null || true)
  want_name=$(onboard_opt name) want_email=$(onboard_opt email)
  if [[ -n "$name" && -n "$email" && "${want_name:-$name}" == "$name" && "${want_email:-$email}" == "$email" ]]; then
    onboard_set name "$name"
    onboard_set email "$email"
    onboard_detail "$name <$email>"
    return 0
  fi
  onboard_detail "git has no user.name and user.email"
  [[ -z "$name$email" ]] || onboard_detail "git has '$name <$email>'"
  return 1
}

onboard_identity() {
  local name email config="$XDG_CONFIG_HOME/git/config"
  ! onboard_identity_detect || return 0
  onboard_ask name "Your name, for git commits" "$(git config --global user.name 2>/dev/null || true)"
  name="$REPLY"
  onboard_ask email "Your email, for git commits" "$(git config --global user.email 2>/dev/null || true)"
  email="$REPLY"
  # git writes ~/.gitconfig unless this file exists. Here a package can own it (the publish step).
  if [[ ! -e "$HOME/.gitconfig" && ! -e "$config" ]]; then
    mkdir -p "${config%/*}"
    : > "$config"
  fi
  git config --global user.name "$name"
  git config --global user.email "$email"
  onboard_identity_detect
}

onboard_github_detect() {
  local login pubkey
  if [[ "$(onboard_opt github)" == no ]]; then
    onboard_state skip
    onboard_detail "skipped (--github no)"
    return 0
  fi
  command -v gh >/dev/null 2>&1 || { onboard_detail "gh is not installed"; return 1; }
  if ! _git_gh_authed; then
    if [[ -n "$(onboard_get github_browser)" ]]; then
      onboard_state skip
      onboard_detail "not signed in to GitHub: that needs a browser, and there is no terminal"
    else
      onboard_detail "not signed in to GitHub"
    fi
    return 1
  fi
  login=$(gh api user -q .login 2>/dev/null || true)
  [[ -z "$login" ]] || onboard_set gh_login "$login"
  pubkey=$(onboard_get pubkey)
  if [[ -n "$pubkey" ]] && ! _git_gh_has_key "$pubkey"; then
    onboard_detail "${login:-signed in}; your ssh key is not on the account"
    return 1
  fi
  onboard_detail "${login:-signed in}${pubkey:+, ssh key on the account}"
}

onboard_github() {
  local pubkey
  ! onboard_github_detect || return 0
  command -v gh >/dev/null 2>&1 || return 1

  if ! _git_gh_authed; then
    # gh auth login --web needs a person at a browser: without a terminal, skipped (not the
    # walk's end), and the row and a next: line say how to finish it
    if [[ ! -t 0 ]]; then
      onboard_set github_browser 1
      _git_next "gh auth login --web --git-protocol ssh --scopes admin:public_key (or set GH_TOKEN), then anfs onboard github"
      onboard_github_detect
      return 1
    fi
    _git_yes github "Sign in to GitHub in your browser (no account yet: https://github.com/signup)" || return 1
    # admin:public_key is what lets gh add your ssh key below
    gh auth login --hostname github.com --git-protocol ssh --skip-ssh-key --web --scopes admin:public_key ||
      anfs_die "gh auth login did not finish"
  fi

  pubkey=$(onboard_get pubkey)
  if [[ -n "$pubkey" ]] && ! _git_gh_has_key "$pubkey"; then
    if _git_yes github "Add your ssh key ($(_git_fingerprint "$pubkey")) to your GitHub account"; then
      printf '%s\n' "$pubkey" | gh ssh-key add - --title "$(hostname -s)" ||
        ppm_fail "gh could not add the key; its token may lack the scope: gh auth refresh -s admin:public_key"
    fi
  fi
  onboard_github_detect
}

# True when your git config is a plain file no package owns, and your repo has no git package
_git_config_loose() {
  local config="$XDG_CONFIG_HOME/git/config"
  [[ -f "$config" && ! -L "$config" && ! -d "$1/packages/git" ]]
}

onboard_publish_detect() {
  local dir url
  dir=$(onboard_user_repo)
  if [[ -z "$dir" ]]; then
    onboard_state n/a
    onboard_detail "no repo of your own yet (the repo step)"
    return 0
  fi
  if [[ "$(onboard_opt publish)" == no ]]; then
    onboard_state skip
    onboard_detail "skipped (--publish no)"
    return 0
  fi
  if _git_config_loose "$dir"; then
    onboard_detail "your git config is not in your repo"
    return 1
  fi
  url=$(onboard_user_repo_url)
  case "$url" in
    git@*|*://*) onboard_detail "$url" ;;
    *)
      if [[ "$(onboard_opt repo)" == new ]]; then
        onboard_detail "your repo is not on GitHub"
        return 1
      fi
      onboard_detail "your repo is on this machine only (--repo new puts it on GitHub)"
      ;;
  esac
}

onboard_publish() {
  local dir url login name=.anfs config="$XDG_CONFIG_HOME/git/config" alias
  ! onboard_publish_detect || return 0
  dir=$(onboard_user_repo)
  # Your repo's alias: its name (ppm_user_repo: the machine's highest-priority source of its own);
  # there is no `user` alias (core anfs-xyil)
  alias=$(ppm_user_repo) || anfs_die "no repo of your own to publish (anfs onboard repo)"

  if _git_config_loose "$dir" && _git_yes publish "Keep your git config in your repo (${dir/#$HOME/~}/packages/git)"; then
    mkdir -p "$dir/packages/git"
    printf 'version: 0.1.0\nauthor: %s\n' "$(id -un)" > "$dir/packages/git/package.yml"
    # Moves the file into the package and stows it back from there
    if "$BIN_DIR/ppm" file add "$alias/git" "$config"; then
      onboard_commit "$dir" "git: my config"
    else
      ppm_fail "ppm file add $alias/git $config failed; your git config is where it was"
    fi
  fi

  url=$(onboard_user_repo_url)
  if [[ "$url" != git@* && "$url" != *://* && "$(onboard_opt repo)" == new ]]; then
    _git_gh_authed || { onboard_detail "not signed in to GitHub (the github step), so your repo stays local"; return 1; }
    login=$(onboard_get gh_login)
    [[ -n "$login" ]] || login=$(gh api user -q .login 2>/dev/null || true)
    [[ -n "$login" ]] || anfs_die "gh does not say who you are (gh api user)"
    url="git@github.com:$login/$name.git"
    _git_yes publish "Create the private repo github.com/$login/$name and push ${dir/#$HOME/~} to it" || return 1
    # The machine's list is written by anfs alone (sources.sh); one it cannot write stops here,
    # before GitHub has a repo the list would not name
    declare -F anfs_gitsrc_env >/dev/null && anfs_gitsrc_env
    gitsrc_list_writable "$GITSRC_LIST" ||
      anfs_die "your source list cannot be written, so your repo cannot be listed by its GitHub URL; your repo stays local"
    # its URL is set by anfs src set-url's writer (core/anfs 0.38.0)
    declare -F gitsrc_set_url >/dev/null ||
      anfs_die "this anfs has no anfs src set-url to list your repo by its GitHub URL (ppm install core/anfs); your repo stays local"
    onboard_commit "$dir" "anfs onboard: $alias, your own source"
    gh repo create "$login/$name" --private --source "$dir" --remote origin --push ||
      anfs_die "gh could not create $login/$name. If it exists already: anfs src remove $alias, move ${dir/#$HOME/~} away, and anfs onboard repo --repo $url"
    # Listed by its URL from here on, in the place anfs onboard's repo step gave it: anfs's own
    # writer (anfs src set-url: one write, in the machine's sources.yml)
    ( gitsrc_set_url "$alias" "$url" ) >/dev/null &&
      [[ "$(onboard_user_repo_url)" == "$url" ]] ||
      anfs_die "could not list your repo as $url; list it by hand: anfs src set-url $alias $url"
    # and the repo names itself in its own declaration (sources.yml at its top), its first repo
    [[ -f "$dir/sources.yml" ]] || printf 'sources: {}\n' > "$dir/sources.yml"
    A="$alias" U="$url" yq -i '.sources = ({strenv(A): {"url": strenv(U)}} + ((.sources // {}) | del(.[strenv(A)]))) | .sources[strenv(A)] style="flow"' "$dir/sources.yml" ||
      ppm_fail "could not name $url in ${dir/#$HOME/~}/sources.yml; add $alias: {url: $url} there"
    onboard_commit "$dir" "sources.yml: the $alias source is $url"
    git -C "$dir" push -q || ppm_fail "git push failed in $dir; push it by hand"
  fi
  onboard_publish_detect
}

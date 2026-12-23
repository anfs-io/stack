# git

# --- config.d: your settings, a package's or yours (anfs-k0ski) -----------------------------------
# git reads one global file, ~/.config/git/config, where `git config --global` writes (your
# identity, git account's accounts, gh's helper), and includes no folder. So this package puts one
# include first in that file, of config.d.index, and writes that index itself: an include of each
# ~/.config/git/config.d/*.conf, in name order, rebuilt after every ppm run (it listens to ppm), so
# a package's file (config.d/20-<organisation>.conf) comes and goes with the package. First, so a
# line of your own in the file wins over a package's. What the install found is recorded
# ($XDG_STATE_HOME/git/include: `created`, `added`), and the remove takes back only what it added,
# as anfs/ssh does its Include.
_GIT_INDEX=config.d.index

_git_conf_dir() { printf '%s/git\n' "${XDG_CONFIG_HOME:-$HOME/.config}"; }
_git_include_record() { printf '%s/git/include\n' "${XDG_STATE_HOME:-$HOME/.local/state}"; }
_git_has_include() {
  [[ -f "$1" ]] && git config --file "$1" --get-all include.path 2>/dev/null | grep -qxF "$_GIT_INDEX"
}

# The index: one include per file of config.d/, in name order. Also ppm's callback (git_ppm_changed)
git_config_d_index() {
  local dir index f
  dir=$(_git_conf_dir)
  index="$dir/$_GIT_INDEX"
  mkdir -p "$dir/config.d"
  {
    printf '# Written by anfs/git (its install, and after every ppm run): one include per file of\n'
    printf '# config.d/, in name order. Never edit it: a file in config.d/ is how to add to it.\n'
    printf '[include]\n'
    for f in "$dir"/config.d/*.conf; do
      [[ -e "$f" ]] || continue
      printf '\tpath = config.d/%s\n' "${f##*/}"
    done
  } > "$index.tmp" && mv -f "$index.tmp" "$index"
}

git_ppm_changed() { git_config_d_index; }

# The include, first in your file; written back in place, so the file keeps its mode (and a link its
# target). A link to nothing is never written through: the line would make a file where it points
_git_include_add() {
  local config record tmp
  config="$(_git_conf_dir)/config"
  record=$(_git_include_record)
  if [[ -L "$config" && ! -e "$config" ]]; then
    user_message "~/.config/git/config is a link to nothing ($(readlink "$config")): config.d is not included; remove the link and install anfs/git again"
    return 0
  fi
  if [[ ! -f "$record" ]]; then
    mkdir -p "${record%/*}"
    {
      [[ -e "$config" ]] || echo created
      _git_has_include "$config" || echo added
    } > "$record"
  fi
  _git_has_include "$config" && return 0
  mkdir -p "${config%/*}"
  tmp=$(mktemp)
  { printf '[include]\n\tpath = %s\n' "$_GIT_INDEX"; [[ ! -f "$config" ]] || cat "$config"; } > "$tmp"
  cat "$tmp" > "$config"
  rm -f "$tmp"
}

# No record (installed before there was one): the line may be yours, so it stays
_git_include_remove() {
  local config record
  config="$(_git_conf_dir)/config"
  record=$(_git_include_record)
  [[ -f "$record" ]] || return 0
  if grep -qx added "$record" && _git_has_include "$config"; then
    if [[ "$(head -n 2 "$config")" == "$(printf '[include]\n\tpath = %s' "$_GIT_INDEX")" ]]; then
      tail -n +3 "$config" > "$record.config" && cat "$record.config" > "$config"
      rm -f "$record.config"
    else
      git config --file "$config" --fixed-value --unset-all include.path "$_GIT_INDEX" || true
    fi
    if grep -qx created "$record" && [[ ! -L "$config" && ! -s "$config" ]]; then
      rm -f "$config"
    fi
  fi
  rm -f "$record"
  rmdir "${record%/*}" 2>/dev/null || true
}

post_install() {
  ! declare -F anfs_callback_register >/dev/null ||
    anfs_callback_register ppm "$PPM_CURRENT_PACKAGE" git_ppm_changed
  git_config_d_index
  _git_include_add
}

# ppm drops this package's registration itself. The index goes, and config.d/ when nothing is in it
post_remove() {
  local dir
  dir=$(_git_conf_dir)
  _git_include_remove
  rm -f "$dir/$_GIT_INDEX"
  rmdir "$dir/config.d" 2>/dev/null || true
}

# --- anfs setup (the contract: anfs/ppm's lib/ppm/onboard.sh) ---------------------------------
#   identity   your git name and email
#   github     sign in with gh, and put your ssh key (the key step's, when there is one) on your account
#              (--github yes|no). The sign-in needs a browser: with no terminal it is skipped and
#              says what to run (a next: line), so `anfs setup -y` unattended goes on past it.
#   publish    your git config into your own repo, and that repo onto GitHub when asked (--repo new)
#              (--publish yes|no)

# gh's token as the shell's gh gets it (anfs/fnox's fnox_wrap): GH_TOKEN through fnox's generated
# global config, which anfs/fnox's fnox.sh writes first when no shell has run it yet (onboarding)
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
  # --includes: your identity may be a package's (config.d), which --global alone does not read
  name=$(git config --global --includes user.name 2>/dev/null || true)
  email=$(git config --global --includes user.email 2>/dev/null || true)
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
  onboard_ask name "Your name, for git commits" "$(git config --global --includes user.name 2>/dev/null || true)"
  name="$REPLY"
  onboard_ask email "Your email, for git commits" "$(git config --global --includes user.email 2>/dev/null || true)"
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
      _git_next "gh auth login --web --git-protocol ssh --scopes admin:public_key (or set GH_TOKEN), then anfs setup github"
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
  local dir url login name=.anfs config="$XDG_CONFIG_HOME/git/config" org
  ! onboard_publish_detect || return 0
  dir=$(onboard_user_repo)
  # Your organisation: the one whose default source is your repo (ppm_user_repo: <org>/anfs, the
  # machine's highest-priority organisation of its own)
  org=$(ppm_user_repo) || anfs_die "no repo of your own to publish (anfs setup repo)"
  org="${org%%/*}"

  if _git_config_loose "$dir" && _git_yes publish "Keep your git config in your repo (${dir/#$HOME/~}/packages/git)"; then
    mkdir -p "$dir/packages/git"
    printf 'version: 0.1.0\nauthor: %s\n' "$(id -un)" > "$dir/packages/git/package.yml"
    # Moves the file into the package and stows it back from there
    if "$BIN_DIR/ppm" file add "$org/git" "$config"; then
      onboard_commit "$dir" "git: my config"
    else
      ppm_fail "ppm file add $org/git $config failed; your git config is where it was"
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
    # The machine's list is written by anfs alone (anfs organization set, anfs source set); one it
    # cannot write stops here, before GitHub has a repo the list would not name
    declare -F anfs_gitsrc_env >/dev/null && anfs_gitsrc_env
    gitsrc_list_writable "$GITSRC_LIST" ||
      anfs_die "your list of organisations cannot be written, so your repo cannot be listed by its GitHub URL; your repo stays local"
    # The repo declares itself first (organization.yml at its top): its name, the organisation's
    # label here, so it keeps that name once its GitHub owner ($login) is its origin, and its
    # default source
    [[ -f "$dir/$GITSRC_DECL" ]] || printf 'sources: {}\n' > "$dir/$GITSRC_DECL"
    N="$org" yq -i '{"name": strenv(N)} + (del(.name)) | .sources = ({"anfs": {"origin": ".anfs"}} + ((.sources // {}) | del(.anfs))) | .sources.anfs style="flow"' "$dir/$GITSRC_DECL" ||
      ppm_fail "could not write ${dir/#$HOME/~}/$GITSRC_DECL; give it name: $org and sources: {anfs: {origin: .anfs}}"
    onboard_commit "$dir" "anfs setup: $org, your own organisation ($GITSRC_DECL)"
    gh repo create "$login/$name" --private --source "$dir" --remote origin --push ||
      anfs_die "gh could not create $login/$name. If it exists already: anfs organization remove $org, move ${dir/#$HOME/~} away, and anfs setup repo --repo $url"
    # Listed by its GitHub URL from here on, its owner the organisation's origin: anfs's own
    # commands, in the machine's list
    { [[ "$login" == "$org" ]] || "$ANFS_DISTRO_BIN/anfs" organization set "$org" origin "$login"; } >/dev/null &&
      "$ANFS_DISTRO_BIN/anfs" source set "$org/anfs" origin "$url" >/dev/null &&
      [[ "$(onboard_user_repo_url)" == "$url" ]] ||
      anfs_die "could not list your repo as $url; list it by hand: anfs organization set $org origin $login; anfs source set $org/anfs origin $url"
  fi
  onboard_publish_detect
}

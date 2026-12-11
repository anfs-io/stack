# bash

# bash's rc paths are fixed, so a distro's own ~/.bashrc (Debian and Fedora both ship one) sits
# exactly where this package links. Move it aside, beside it as .pre-ppm: otherwise the install
# stops on it as a conflict, and -f would only move it to ppm's backup. The user keeps the file
# and can copy anything they want into their own repo.
# ~/.profile is left alone, but note that shipping ~/.bash_profile stops bash login shells from
# reading it — .bashrc sets the base env (PATH, brew, XDG) itself for that reason.
pre_install() {
  local f saved moved=""
  for f in .bashrc .bash_profile .bash_login; do
    [[ -e "$HOME/$f" && ! -L "$HOME/$f" ]] || continue
    saved="$HOME/$f.pre-ppm"
    # Never clobber an earlier backup
    local n=1
    while [[ -e "$saved" ]]; do
      saved="$HOME/$f.pre-ppm.$n"
      n=$((n + 1))
    done
    mv "$HOME/$f" "$saved"
    moved="${moved:+$moved, }$f -> $(basename "$saved")"
  done
  [[ -z "$moved" ]] || user_message "Moved your existing bash config aside: $moved"
}

# macOS only: on macOS the bash you want as a login shell is brew's 5.x — /bin/bash is 3.2.57 and
# Apple will never move off it (GPLv3). On Linux the distro bash is already 5.2+ and is the one to
# use: brew's Linux prefix is under /home, which may not be mounted when login runs (autofs, NFS);
# SELinux labels binaries there user_home_t rather than shell_exec_t; and brew may link its own
# glibc. stack/zsh's package.yml makes the same call for the same reason, taking zsh from the
# distro so the login shell is a path in /etc/shells.
#
# ppm_login_shell makes it the login shell only when PPM_LOGIN_SHELL is bash (ppm.env).
# The path is $(brew_prefix)/bin/bash, never `command -v bash`: hooks run under whatever bash won
# the PATH race, which in a nested login shell may be /bin/bash itself, so resolving through PATH
# could register the very 3.2 we are escaping and still look like a success. It is also the
# stable path — brew repoints that symlink on every upgrade, so a resolved Cellar path would
# break login the next time bash is bumped.
post_install() {
  [[ "$(os)" == "macos" ]] || return 0
  local prefix
  prefix=$(brew_prefix)
  [[ -n "$prefix" && -x "$prefix/bin/bash" ]] || return 0
  ppm_login_shell bash "$prefix/bin/bash"
}

# Put back the most recent backup if this package's link is gone, so removing stack/bash leaves a
# working shell on a machine whose distro rc we moved aside.
#
# The login shell is deliberately left as it is. ppm remove does not uninstall brew's bash
# (package.yml declares no brew: [bash] — install.sh owns it as an untracked bootstrap formula),
# so the shell keeps working and there is nothing to rescue; changing someone's login shell
# during a remove would be a bigger surprise than leaving it. The /etc/shells line stays for the
# same reason plus two more: it is machine-wide, and it is still accurate. Just say what to run.
post_remove() {
  local f
  for f in .bashrc .bash_profile .bash_login; do
    [[ -e "$HOME/$f.pre-ppm" && ! -e "$HOME/$f" ]] || continue
    mv "$HOME/$f.pre-ppm" "$HOME/$f"
    user_message "Restored your original $f"
  done

  [[ "$(os)" == "macos" ]] || return 0
  local prefix current
  prefix=$(brew_prefix)
  [[ -n "$prefix" ]] || return 0
  current=$(dscl . -read "/Users/$(id -un)" UserShell 2>/dev/null | awk '{print $2}') || current=""
  [[ "$current" == "$prefix/bin/bash" ]] || return 0
  user_message "Your login shell is still $current. Removing this package does not uninstall it, so it keeps working.\nTo switch back: chsh -s /bin/zsh"
}

# git-secrets.sh — gh gets GH_TOKEN from fnox when it runs, never from the shell's environment
# (ADR anfs-001). The token is declared in your layer of git: ~/.config/fnox/git.toml. Without
# stack/fnox the event never fires and gh is plain gh. Portable: bash 5.2 and zsh.

_git_secrets() { fnox_wrap gh GH_TOKEN; }
anfs_on fnox.loaded _git_secrets

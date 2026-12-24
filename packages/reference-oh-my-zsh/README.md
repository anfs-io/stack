# anfs/reference-oh-my-zsh

The anfs reference config (anfs-k0ski): the anfs author's own working setup, published to start from
and to show what can be customised and how. Layer `person`: it depends on its framework package and
writes only into that package's drop-in folders. Over anfs/oh-my-zsh (oh-my-zsh on anfs/zsh, with
powerlevel10k checked out).

- `~/.config/zsh/00-env/reference-oh-my-zsh.zsh`: the theme, powerlevel10k, and the plugins
  (ansible, aws, debian, docker, docker-compose, gem, git, helm, kubectl, nmap, python, rails, ruby,
  ssh), set before anfs/oh-my-zsh's `10-lib` file reads them.
- `~/.config/zsh/30-ui/p10k.zsh`: powerlevel10k's configuration (`p10k configure` wrote it: classic,
  two lines, `user@host` from `hostname -f`).
- `~/.config/zsh/.early.zsh`: powerlevel10k's instant prompt, which anfs/zsh's `.zshrc`
  sources first.

## Making it yours

Install it as it is (`ppm install anfs/reference-oh-my-zsh`), then set your own in a later file of
the band, `~/.config/zsh/00-env/<you>.zsh` (a later `ZSH_THEME=` or `plugins=(...)` wins); `p10k
configure` writes its own file, which you keep in a package of yours in place of this one's. Or
start from a copy in a package of your own organisation (`<org>/oh-my-zsh`, which layers over
anfs/oh-my-zsh by name) and leave this package out. Removing it gives oh-my-zsh's own theme and
plugins back in the next shell (anfs-k0ski).

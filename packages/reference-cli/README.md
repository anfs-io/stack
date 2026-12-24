# anfs/reference-cli

The anfs reference config (anfs-k0ski): the anfs author's own working setup, published to start from
and to show what can be customised and how. Layer `person`: it depends on its framework package and
writes only into that package's drop-in folders. Over anfs/cli (bat, fzf, htop, tree and fzf's key
bindings).

- `~/.inputrc`: readline in vi mode (`set editing-mode vi`), with the mode shown in the prompt, for
  every program that reads a line with readline (bash, irb, psql...). readline reads one file and no
  folder, so this package owns the whole file.
- `~/.config/sh/20-tools/reference-cli.sh`, in zsh and bash: bat as `PAGER` (git's diffs too),
  `ff` (fzf as a filter), `bata` (bat every file under here, or `-i` to pick them), `tsa` (tree with
  the hidden files and without `PPM_IGNORE_DIRS`), `tsac` (of `~/.config`), `tsap <package>` (of a
  package's directory), `ip_addr` (this machine's IPv4, `ip_addr cidr` with its prefix), and, on
  macOS, `up` (caffeinate: the display stays on).
- `~/.config/sh/30-ui/reference-cli.sh`: `xt` (TERM=xterm-256color, for a remote that knows no
  other).

## Making it yours

Install it as it is (`ppm install anfs/reference-cli`), then add your own in a later file of a band
(`~/.config/sh/30-ui/<you>.sh`: an alias there wins; `unalias ff` takes one back), or reassign
`PPM_IGNORE_DIRS` there. readline's keys are the whole `~/.inputrc`: to change them, start from a
copy in a package of your own organisation (`<org>/cli`, which layers over anfs/cli by name) and
leave this package out. Removing it gives readline's emacs keys and the plain tools back
(anfs-k0ski).

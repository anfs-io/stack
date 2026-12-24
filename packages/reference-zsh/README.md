# anfs/reference-zsh

The anfs reference config (anfs-k0ski): the anfs author's own working setup, published to start from
and to show what can be customised and how. Layer `person`: it depends on its framework package and
writes only into that package's drop-in folders. Over anfs/zsh (plain zsh and its bands,
`~/.config/zsh/<band>/`).

- `~/.config/zsh/30-ui/reference.zsh`: vi keys (`bindkey -v`), `ag <pattern>` (the aliases matching
  it), `zconf` (edit zsh's config) and `lcd <link>` (cd to where a link points). Removing it gives
  anfs/zsh's emacs keys back in the next shell.

## Making it yours

Install it as it is (`ppm install anfs/reference-zsh`), then change what you want in a file of your
own that loads after it: a file of your own in a band (`~/.config/zsh/30-ui/<you>.zsh`, or
`90-local/` by hand): `bindkey -e` there takes the emacs keys back. Or start from a copy: put these
files in a package of your own organisation, `<org>/zsh` (it layers over anfs/zsh by name: `ppm
install zsh` brings both), with your own names (`30-ui/<you>.zsh`), and leave this package out.
Removing it gives the program back as anfs/zsh alone leaves it (anfs-k0ski).

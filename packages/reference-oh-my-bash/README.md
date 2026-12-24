# anfs/reference-oh-my-bash

The anfs reference config (anfs-k0ski): the anfs author's own working setup, published to start from
and to show what can be customised and how. Layer `person`: it depends on its framework package and
writes only into that package's drop-in folders. Over anfs/oh-my-bash (oh-my-bash on anfs/bash).

- `~/.config/bash/00-env/reference-oh-my-bash.bash`: the theme `powerbash10k` (p10k's look; it needs
  a Nerd Font), the plugins `git`, `ansible` and `kubectl`, and the `ls` aliases, set before
  anfs/oh-my-bash's `10-lib` file reads them.

## Making it yours

Install it as it is (`ppm install anfs/reference-oh-my-bash`), then set your own in a later file of
the band, `~/.config/bash/00-env/<you>.bash` (a later `OSH_THEME=` wins). Or start from a copy in a
package of your own organisation (`<org>/oh-my-bash`, which layers over anfs/oh-my-bash by name)
and leave this package out. Removing it gives oh-my-bash's own theme, plugins and aliases back in
the next shell (anfs-k0ski).

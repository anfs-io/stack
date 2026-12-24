# ~/.config/zsh/.zshrc — zsh assembled from package snippets (anfs/zsh)
#
# Plain zsh, complete with no framework: completion, history, options, keys, a prompt and the
# aliases our files call are anfs/zsh's own band snippets (10-lib/, 30-ui/). A framework
# (anfs/oh-my-zsh) is a package that adds a snippet of its own; removing it leaves this shell.
# This file holds only the base: an early hook, the base environment and anfs's line (.base.zsh,
# which .zprofile sources too: XDG, PATH, ensure_path, Homebrew, the bands through core's loader)
# and compinit.

# The early hook: a file a package ships to run first thing in an interactive shell, before any
# snippet can print or read (a content package's powerlevel10k instant prompt, anfs-k0ski). The
# bands are too late for that: any snippet from sh/00-env/ on may print or read. A dotfile, as
# .zshrc: no band. Names no framework.
[[ -r ${ZDOTDIR:-$HOME/.config/zsh}/.early.zsh ]] && source ${ZDOTDIR:-$HOME/.config/zsh}/.early.zsh

# The base environment, then the snippets (.base.zsh): after the early hook, which runs before
# any snippet can print or read. In an interactive login shell too: .zprofile leaves it to this
# file, so it runs once, after macOS's path_helper (/etc/zprofile). The one beside this file's
# real path (%x:A, through ppm's link): a source updated before its package is installed again
# has it there, never a .zshrc whose .base.zsh is not linked yet.
source "${${(%):-%x}:A:h}/.base.zsh"

# compinit, once, after every snippet: the 20-tools/ files' anfs_complete calls have written their
# completions into $PPM_FPATH by now, so a tool installed since the last shell completes in this
# one. A compdef called before this was queued (10-lib/completion.zsh); a framework that ran
# compinit itself is not run again.
(( $+functions[_zsh_compinit] )) && _zsh_compinit

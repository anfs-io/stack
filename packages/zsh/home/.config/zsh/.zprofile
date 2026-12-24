# ~/.config/zsh/.zprofile — a login shell's environment (anfs/zsh)
#
# A login shell that is not interactive (`zsh -l -c`: pmm exec, an agent's or a script's login
# shell) reads ~/.zshenv and this file, never .zshrc: the base environment and the 00-env band
# come from .base.zsh here, so it finds anfs, ppm and what the 00-env band puts on PATH
# (anfs-ugcc, as anfs/bash's .bashrc does for `bash -l -c`). After /etc/zprofile (macOS's
# path_helper), so PATH's order is ours. An interactive one gets them from .zshrc, after its
# early hook. .base.zsh is the one beside this file's real path, as .zshrc's.
if [[ ! -o interactive ]]; then
  source "${${(%):-%x}:A:h}/.base.zsh"
fi

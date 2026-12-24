# cli.sh — anfs/cli's tools, in either shell (sourced by both the bash and the zsh rc). fzf's key
# bindings are 30-ui/cli.sh. A framework package (anfs-k0ski): the tools and what makes their names
# work, no opinions; aliases, functions, a pager or readline's keys are a content package's.

# Debian's apt package installs the binary as batcat; Homebrew's is bat
command -v bat >/dev/null 2>&1 || { command -v batcat >/dev/null 2>&1 && alias bat=batcat; }

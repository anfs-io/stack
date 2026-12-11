# instant-prompt.zsh — powerlevel10k's instant prompt (stack/oh-my-zsh). stack/zsh's .zshrc
# sources this file first thing, before any snippet: it shows the last prompt at once while the
# rest of the shell loads. Anything that asks for input at startup must come before it (nothing
# we ship does). The cache it reads is written by p10k (30-ui/p10k.zsh,
# POWERLEVEL9K_INSTANT_PROMPT); without one, this does nothing.
if [[ -r "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh" ]]; then
  source "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh"
fi

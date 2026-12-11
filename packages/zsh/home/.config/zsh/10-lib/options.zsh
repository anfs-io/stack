# 10-lib/options.zsh — shell options and widgets every snippet can count on (stack/zsh)

setopt auto_cd                # a directory name alone cds into it
setopt auto_pushd             # cd pushes onto the directory stack
setopt pushd_ignore_dups
setopt pushd_minus
setopt interactive_comments   # # starts a comment on the command line too
setopt multios                # echo >a >b
setopt long_list_jobs

# Word motions stop at / . - _ and the like (^W deletes one path component)
WORDCHARS=''

# Functions snippets use without loading them themselves (core's anfs.zsh: add-zsh-hook)
autoload -Uz add-zsh-hook is-at-least

# Quote URLs as they are typed or pasted
autoload -Uz bracketed-paste-magic url-quote-magic
zle -N bracketed-paste bracketed-paste-magic
zle -N self-insert url-quote-magic

# 00-env/zsh.zsh — where zsh finds completions, and pager defaults (stack/zsh)

# Generated completion files: core/anfs's anfs_complete writes _<cmd> here; core's anfs.zsh reads
# it. Data, not cache, but regenerated on demand: anfs_complete's staleness check rewrites a missing or
# old file, so nothing is ever migrated into it. On fpath here, in 00-env, so that whoever runs
# compinit (.zshrc's _zsh_compinit, or a framework's snippet in 10-lib) finds it whatever the
# order of the files in a band.
export PPM_FPATH=$XDG_DATA_HOME/zsh/completions
[[ -d $PPM_FPATH ]] || mkdir -p $PPM_FPATH
(( ${fpath[(Ie)$PPM_FPATH]} )) || fpath=($PPM_FPATH $fpath)

# A pager for man, git and the like, unless one is set already
if [[ -z $PAGER ]] && (( $+commands[less] )); then
  export PAGER=less
fi
[[ -n $LESS ]] || export LESS=-R

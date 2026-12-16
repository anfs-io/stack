# solana.sh (stack/solana), the env band: every shell, `bash -lc` and agents' included
# (stack/bash's ~/.bashrc stops after 00-env for a non-interactive shell)

# the active Agave release: solana, cargo-build-sbf, agave-install
ensure_path "$XDG_DATA_HOME/solana/install/active_release/bin"
# avm's bin: `anchor` (avm's proxy, which picks a project's Anchor) and anchor-<version>
ensure_path "$HOME/.avm/bin"

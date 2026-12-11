# nvim-secrets.sh — nvim gets avante's key from fnox when it starts, never from the shell's
# environment (ADR anfs-001). avante reads AVANTE_ANTHROPIC_API_KEY before ANTHROPIC_API_KEY; the
# scoped name keeps the key from other tools that read the plain one. Declared in your layer of
# nvim: ~/.config/fnox/nvim.toml. Without stack/fnox the event never fires and nvim is plain nvim.
# Portable: bash 5.2 and zsh.

_nvim_secrets() { fnox_wrap nvim AVANTE_ANTHROPIC_API_KEY; }
anfs_on fnox.loaded _nvim_secrets

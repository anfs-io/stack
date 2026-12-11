# pi-secrets.sh — pi gets its Anthropic key from fnox when it starts, never from the shell's
# environment (ADR anfs-001). pi's Anthropic provider reads ANTHROPIC_API_KEY. Declared in your
# layer of pi: ~/.config/fnox/pi.toml. Without stack/fnox the event never fires and pi is plain pi.
# Portable: bash 5.2 and zsh.

_pi_secrets() { fnox_wrap pi ANTHROPIC_API_KEY; }
anfs_on fnox.loaded _pi_secrets

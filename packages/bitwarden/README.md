# bitwarden — Bitwarden plumbing for vsm

**A plumbing package, not one you work with.** It installs the Bitwarden CLI (`bw`, Homebrew's
`bitwarden-cli`, on macOS and Linux) and declares itself a vsm backend
(`meta: {vsm: {backend: bitwarden}}`), so vsm's onboarding offers it beside stack/1password's 1Password
(`ppm list --all --meta vsm.backend`). Having both installed is normal; neither bootstraps the
other.

**What is here now** (anfs-dev's units/vsm/05-bitwarden, "Decided" 5): the package and its
onboarding declarations, so `anfs onboard --collect` asks them:

| Question (`anfs onboard --<name>`) | |
| --- | --- |
| `bitwarden-email` | your login (default: git's email) |
| `bitwarden-unattended` | yes/no: agents and jobs use an API key |
| `bitwarden-client-id` | the API key's client_id (when unattended) |
| `bitwarden-client-secret` | its client_secret (when unattended): asked hidden, never written to the answers file |
| `bitwarden-folder` | the shared folder vsm uses as its vault (default `<user>-dev`) |

Applying the step is a stub: it says `Bitwarden integration: vsm/05` and does nothing.

**What vsm/05 adds:** vsm's `bitwarden` plugin (`~/.local/lib/vsm.d/bitwarden/`), `bw login` /
`bw unlock` (the master password typed once a session, never kept), the API key in the OS
keychain (never a plain file, never another backend), reading items.

Tests: `tests/bitwarden.bats` (the declarations); the onboarding walk over them is in
stack/git's `tests/onboard.bats`.

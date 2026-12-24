# opencode
#
# opencode itself is declared in .config/mise and installed by ppm. agm's guard plugin is linked into
# opencode's own place by agm apply (its adapter's hooks sync); its removal takes that link out. From
# the package's own copy: post_remove runs after the unstow.

post_remove() {
  "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/home/.local/lib/agm.d/opencode/adapter" hooks remove || true
}

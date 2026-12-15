# stack/chorus
#
# Installs chorus (~/.local/bin/chorus), an agent-first project manager (units/chorus.md): the
# projects it finds (each defined in its docs repo by chorus.yml), whether a path in one may be
# changed now (chorus check), what an agent should know on starting there (chorus brief), and the
# person's way past the guard (chorus skip). It still lists chorus documents (chorus ls, show), as
# it did in stack/obsidian.
#
# The harness adapters are in ~/.local/lib/chorus/<harness>/ (one link). post_install writes the
# adapter of each installed harness (chorus hooks install: Claude Code's hooks merged into
# ~/.claude/settings.json, only ours, everyone else's kept; OpenCode's plugin linked as
# ~/.config/opencode/plugins/chorus.ts; Pi's extension as ~/.pi/agent/extensions/chorus.ts);
# post_remove takes them out (chorus hooks remove). Both run this package's own copy: post_remove
# runs after the unstow. Install a harness later (ppm install stack/claude, stack/opencode,
# stack/pi) and run `chorus hooks install` again.
#
# ~/.config/chorus/chorus.env (the settings) is linked; nothing else is written into
# ~/.config/chorus: a project is declared in its docs repo (chorus.yml). `chorus timer install`
# (the daily reports) is the person's to run: an install loads no timer.
#
# chorus-notify (chorus notify: the bus's events from every host as OS notifications) is a user
# service that comes with the chorus stack: post_install writes and loads it when the bus is here
# (core/nats's STATE: the chorus stack installs core/nats first) and CHORUS_NOTIFY is on;
# post_remove unloads and deletes it.

_chorus() { "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/home/.local/bin/chorus" "$@"; }

post_install() {
  _chorus hooks install || ppm_fail "stack/chorus could not write its harness hooks (above): fix that, then chorus hooks install" || true
  if [[ -f "${NATS_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}/nats}/port" ]]; then
    _chorus notify install || ppm_fail "stack/chorus could not write chorus-notify (above): fix that, then chorus notify install" || true
  fi
  user_message "chorus finds a project in its docs repo (chorus.yml; chorus project list). To declare one:\n" \
               "  chorus project add <name> --source <repo id> --repo <id>... [--level warn]\n" \
               "A ~/.config/chorus/projects/<name>.yml of chorus 0.10 is no longer read: chorus project import <name>"
}

post_remove() {
  _chorus hooks remove || true
  _chorus notify remove || true
  user_message "Left in place: each docs repo's chorus.yml (your projects) and \$XDG_STATE_HOME/chorus (the skips' record)."
}

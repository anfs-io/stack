# claude.sh — portable (bash and zsh). Claude Code's session leaves CLAUDECODE and CLAUDE_* in
# the environment of what it runs; anfs's tests clear every variable under the prefixes
# ANFS_TEST_UNSET names (core AGENTS.md, "Testing"), so this package adds Claude Code's: core's
# tests name no harness.
case " ${ANFS_TEST_UNSET:-} " in
  *" CLAUDE "*) ;;
  *) export ANFS_TEST_UNSET="${ANFS_TEST_UNSET:+$ANFS_TEST_UNSET }CLAUDE" ;;
esac

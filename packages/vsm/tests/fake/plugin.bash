# The plugin vsm's suites run against (tests/helper.bash): the fake one, in tests/fake/fake.sh.
# A suite selects another with VSM_TEST_PLUGIN=<its plugin.bash> (stack/1password's runs them with the
# 1password plugin), which defines the same five things.

# The type, as accounts.yml names it
PT=fake

# Put the plugin in place in the temp HOME (and any stub it needs on $STUB)
plugin_setup() {
  ln -s "$(cd "$VSM_PKG/tests/fake" && pwd -P)" "$HOME/.local/lib/vsm.d/fake"
}

# A secret reference into <vault> to <item>, as the type writes it ([field]: credential)
test_ref() { printf 'fake://%s/%s/%s\n' "$1" "$2" "${3:-credential}"; }

# The arguments every item operation was given, one call a line (the value must never be there)
plugin_argv() { cat "$VSM_TEST_BACKEND/argv.log" 2>/dev/null || true; }

# The provider lines vsm writes for an account
# provider_lines <id> [cache_ttl] [max_cache_ttl]: the plugin's lines for an account
provider_lines() {
  printf 'type = "plain"\n'
  [[ -z "${2:-}" ]] || printf 'cache_ttl = "%s"\n' "$2"
  [[ -z "${3:-}" ]] || printf 'max_cache_ttl = "%s"\n' "$3"
}

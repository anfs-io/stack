# The plugin vsm's suites run against (tests/helper.bash): the fake one, in tests/fake/fake.sh.
# A suite selects another with VSM_TEST_PLUGIN=<its plugin.bash> (stack/op's runs them with the
# 1password plugin), which defines the same four things.

# The type, as accounts.yml names it
PT=fake

# Put the plugin in place in the temp HOME (and any stub it needs on $STUB)
plugin_setup() {
  ln -s "$(cd "$VSM_PKG/tests/fake" && pwd -P)" "$HOME/.local/lib/vsm.d/fake"
}

# A secret reference into <vault>, as the type writes it
test_ref() { printf 'fake://%s/%s/credential\n' "$1" "$2"; }

# The provider lines vsm writes for an account
provider_lines() { printf 'type = "plain"\n'; }

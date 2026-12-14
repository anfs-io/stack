# The plugin vsm's suites run against (tests/helper.bash): the fake one, in tests/fake/fake.sh.
# A suite selects another with VSM_TEST_PLUGIN=<its plugin.bash> (stack/1password's and
# stack/bitwarden's run them with their plugins), which defines everything this file does (PT,
# plugin_setup, test_ref, test_prov, test_change, test_remote, test_vault_keys, TEST_FIELD,
# TEST_CATEGORY, TEST_MOVE_NEW_ID, TEST_REF_UNDECLARED, provider_lines, plugin_argv), and
# plugin_account_added and PLUGIN_SKIP_TAGS (bats --filter-tags) when it needs them.

# The type, as accounts.yml names it
PT=fake

# Put the plugin in place in the temp HOME (and any stub it needs on $STUB)
plugin_setup() {
  ln -s "$(cd "$VSM_PKG/tests/fake" && pwd -P)" "$HOME/.local/lib/vsm.d/fake"
}

# A secret reference into <vault> to <item>, as the type writes it ([field]: credential)
test_ref() { printf 'fake://%s/%s/%s\n' "$1" "$2" "${3:-credential}"; }

# The provider a secret into <vault> of <account> names: the account's (a type whose reference
# names no vault, bitwarden, names the vault's own)
test_prov() { printf '%s\n' "$1"; }

# The field an item holds its value in when none is named; the category an item_list gives for
# the backend's items (backend_item's)
TEST_FIELD=credential TEST_CATEGORY=API_CREDENTIAL

# What vsm init says of an account of the backend's plan <plan> (backend_account's: business,
# teams, individual, families): remote true or false, and the plan as the plugin names it
test_remote() {
  case "$1" in business|teams) printf 'remote true (%s)\n' "$1" ;; *) printf 'remote false (%s)\n' "$1" ;; esac
}

# The arguments every item operation was given, one call a line (the value must never be there)
plugin_argv() { cat "$VSM_TEST_BACKEND/argv.log" 2>/dev/null || true; }

# The provider lines vsm writes for an account
# provider_lines <id> [cache_ttl] [max_cache_ttl]: the plugin's lines for an account
provider_lines() {
  printf 'type = "plain"\n'
  [[ -z "${2:-}" ]] || printf 'cache_ttl = "%s"\n' "$2"
  [[ -z "${3:-}" ]] || printf 'max_cache_ttl = "%s"\n' "$3"
}

# How item mv shows a reference's change, <from> -> <to> (an account roteoh's):
# test_change <from vault> <to vault> <item> [field] [the item after the move]
test_change() { printf '%s -> %s\n' "$(test_ref "$1" "$3" "${4:-}")" "$(test_ref "$2" "${5:-$3}" "${4:-}")"; }

# Whether a move gives the item a new id; whether a reference into an undeclared vault is read
TEST_MOVE_NEW_ID=true TEST_REF_UNDECLARED=true

# The type's own keys of a declared vault, as vaults.yml lines (vsm vault record writes them):
# test_vault_keys <account id> <vault>
test_vault_keys() { :; }

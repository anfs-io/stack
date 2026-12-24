#!/usr/bin/env bats
# anfs/reference-ruby (anfs-k0ski): its three files parse as their programs read them: .gemrc and
# RuboCop's config as YAML (RuboCop's after ERB), pryrc as Ruby.
#   bats packages/reference-ruby/tests </dev/null

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  command -v ruby >/dev/null 2>&1 || skip "no ruby"
}

@test ".gemrc: no documents; RuboCop: double quotes, the target from RUBOCOP_TARGET_VERSION; pryrc parses" {
  run ruby -ryaml -e 'puts YAML.load_file(ARGV[0])["gem"]' "$PKG/home/.gemrc"
  [ "$output" = --no-document ]
  run env RUBOCOP_TARGET_VERSION=3.4 ruby -ryaml -rerb -e 'c = YAML.load(ERB.new(File.read(ARGV[0])).result); puts c["AllCops"]["TargetRubyVersion"], c["Style/StringLiterals"]["EnforcedStyle"]' "$PKG/home/.config/rubocop/config.yml"
  [ "${lines[0]}" = 3.4 ]
  [ "${lines[1]}" = double_quotes ]
  run ruby -c "$PKG/home/.config/pry/pryrc"
  [ "$status" -eq 0 ]
}

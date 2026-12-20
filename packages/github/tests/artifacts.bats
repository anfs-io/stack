#!/usr/bin/env bats
# stack/github's vrm artifacts adapter (home/.local/lib/vrm.d/github/artifacts), against a
# file:// tree standing for the releases API: no network.
# Run: timeout 60 bats packages/github/tests/artifacts.bats </dev/null

setup() {
  A="$BATS_TEST_DIRNAME/../home/.local/lib/vrm.d/github/artifacts"
  API="$BATS_TEST_TMPDIR/api"
  export GITHUB_API_URL="file://$API" VRM_REPO=acme/runtime VRM_TAG=v0.2.0 VRM_GITHUB_POLL=1 VRM_TIMEOUT=3
  mkdir -p "$API/repos/acme/runtime/releases/tags" "$BATS_TEST_TMPDIR/dl"
  REL="$API/repos/acme/runtime/releases/tags/v0.2.0.json"
}

sha() { printf '%064d' "$1"; }

publish() {
  printf '%s  acmed-v0.2.0-darwin-arm64.tar.gz\n%s  acmed-v0.2.0-linux-amd64.tar.gz\n' "$(sha 1)" "$(sha 2)" > "$BATS_TEST_TMPDIR/dl/SHA256SUMS"
  printf '{"tag_name":"v0.2.0","assets":[{"name":"x.tar.gz","browser_download_url":"file://%s/dl/x"},{"name":"SHA256SUMS","browser_download_url":"file://%s/dl/SHA256SUMS"}]}\n' \
    "$BATS_TEST_TMPDIR" "$BATS_TEST_TMPDIR" > "$REL"
}

@test "a published release: its SHA256SUMS printed, sha256sum's form" {
  publish
  run "$A"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$(sha 1)  acmed-v0.2.0-darwin-arm64.tar.gz" ]
  [ "${#lines[@]}" -eq 2 ]
}

@test "no release yet: it waits, and prints the sums once the release has them" {
  ( sleep 1; publish ) &
  run "$A"
  wait
  [ "$status" -eq 0 ]
  [[ "$output" == *"waiting for its release's SHA256SUMS"* ]]
  [[ "$output" == *"$(sha 2)  acmed-v0.2.0-linux-amd64.tar.gz"* ]]
}

@test "never published: it stops at VRM_TIMEOUT; a release without the asset is not published" {
  printf '{"tag_name":"v0.2.0","assets":[]}\n' > "$REL"
  run "$A"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no release with SHA256SUMS after 3s"* ]]
}

@test "an asset with no sums in it, and vrm's variables missing" {
  publish
  echo nothing > "$BATS_TEST_TMPDIR/dl/SHA256SUMS"
  run "$A"
  [ "$status" -eq 1 ]
  [[ "$output" == *"holds no sums"* ]]
  VRM_REPO='' run "$A"
  [ "$status" -eq 64 ]
}

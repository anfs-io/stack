#!/usr/bin/env bats
# git_gh_env (ppm.d/git/gh.sh): gh's token as the shell's gh gets it, through anfs/fnox's own
# wrapper (this clone's fnox.sh), for anfs/git's setup steps and git-account alike. A stub fnox
# serves values from a file and declares the names in $FNOX_DECLARED (no secret store, no op);
# gh is never run. A temp HOME with every XDG_* inside it.
# Run: bats packages/git/tests/gh-token.bats </dev/null

setup() {
  PKGS="$(cd "$BATS_TEST_DIRNAME/../.." && pwd -P)"
  GH_SH="$PKGS/git/home/.local/lib/ppm.d/git/gh.sh"
  T=$(cd -P "$BATS_TEST_TMPDIR" && pwd -P)
  mkdir -p "$T/home/.config/sh/20-tools" "$T/home/.config/fnox" "$T/stub"
  ln -s "$PKGS/fnox/home/.config/sh/20-tools/fnox.sh" "$T/home/.config/sh/20-tools/fnox.sh"
  echo '[daemon]' > "$T/home/.config/fnox/config.toml"
  # fnox: `--if-missing error get VAR` prints VAR's line of $FNOX_VALUES (VAR=value), else fails;
  # `list` prints a table of $FNOX_DECLARED's names. Each call is logged.
  cat > "$T/stub/fnox" <<'EOF'
#!/bin/sh
echo "fnox $*" >> "$FNOX_LOG"
while :; do
  case $1 in --if-missing) shift 2 ;; --no-color) shift ;; *) break ;; esac
done
case $1 in
  get)
    line=$(grep "^$2=" "$FNOX_VALUES" 2>/dev/null) || { echo "Error: $2 not found" >&2; exit 1; }
    printf '%s\n' "${line#*=}" ;;
  list)
    echo " Key  Type"
    for k in $FNOX_DECLARED; do echo " $k  provider (personal)"; done ;;
  *) exit 1 ;;
esac
EOF
  # gh: never to be run here
  printf '#!/bin/sh\necho "gh $*" >> "%s/gh.log"\n' "$T" > "$T/stub/gh"
  chmod +x "$T/stub/fnox" "$T/stub/gh"
  : > "$T/fnox.log"
  BASH5=bash
  [ -x "${HOMEBREW_PREFIX:-/nonexistent}/bin/bash" ] && BASH5="$HOMEBREW_PREFIX/bin/bash"
}

# token [VAR=value...]: GH_TOKEN after git_gh_env, in a bash 5.2+ with the stubs first on PATH
token() {
  env -i PATH="$T/stub:/usr/bin:/bin" HOME="$T/home" XDG_CONFIG_HOME="$T/home/.config" \
    XDG_STATE_HOME="$T/home/.local/state" FNOX_LOG="$T/fnox.log" FNOX_VALUES="$T/values" "$@" \
    "$BASH5" --norc --noprofile -c '
      [ "$(command -v fnox)" = "$1/stub/fnox" ] || { echo "not the stub fnox"; exit 98; }
      . "$2"; git_gh_env; printf "%s" "${GH_TOKEN-unset}"' _ "$T" "$GH_SH" </dev/null
}

@test "GH_TOKEN declared: it is exported" {
  echo 'GH_TOKEN=tok' > "$T/values"
  run token FNOX_DECLARED=GH_TOKEN
  [ "$status" -eq 0 ]
  [ "$output" = tok ]
  [ ! -e "$T/gh.log" ]
}

@test "a token declared for gh alone (GH__GH_TOKEN): exported as GH_TOKEN, as the shell's gh gets it" {
  echo 'GH__GH_TOKEN=for-gh' > "$T/values"
  run token FNOX_DECLARED=GH__GH_TOKEN
  [ "$output" = for-gh ]
  grep -qx 'fnox --if-missing error get GH__GH_TOKEN' "$T/fnox.log"
}

@test "both declared in one scope: the prefixed name wins" {
  printf 'GH_TOKEN=plain\nGH__GH_TOKEN=for-gh\n' > "$T/values"
  run token FNOX_DECLARED="GH_TOKEN GH__GH_TOKEN"
  [ "$output" = for-gh ]
}

@test "nothing declared, or declared and not resolving: GH_TOKEN stays unset, nothing said" {
  run token FNOX_DECLARED=OTHER
  [ "$output" = unset ]
  : > "$T/values"
  run token FNOX_DECLARED=GH_TOKEN
  [ "$output" = unset ]
}

@test "GH_TOKEN set already: kept, fnox not asked" {
  echo 'GH_TOKEN=tok' > "$T/values"
  run token FNOX_DECLARED=GH_TOKEN GH_TOKEN=mine
  [ "$output" = mine ]
  [ ! -s "$T/fnox.log" ]
}

@test "no fnox.sh (anfs/fnox not installed): nothing" {
  rm "$T/home/.config/sh/20-tools/fnox.sh"
  echo 'GH_TOKEN=tok' > "$T/values"
  run token FNOX_DECLARED=GH_TOKEN
  [ "$output" = unset ]
  [ ! -s "$T/fnox.log" ]
}

@test "one copy: install.sh and git-account source it, neither defines its own" {
  run grep -nE '^[[:space:]]*_?(git_)?gh_env\(\)' "$PKGS/git/install.sh" "$PKGS/git/home/.local/bin/git-account"
  [ "$status" -eq 1 ]
  grep -q 'ppm.d/git/gh.sh"' "$PKGS/git/install.sh"
  grep -q 'ppm.d/git/gh.sh"' "$PKGS/git/home/.local/bin/git-account"
}

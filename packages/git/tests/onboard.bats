#!/usr/bin/env bats
# The steps anfs/git and anfs/ssh bring to `anfs setup`: one walk through both, since each
# reads what the other found (the key, who you are on GitHub). anfs/1password brings none (removed in
# secrets/03: secrets setup is vsm's). The real anfs and ppm commands run in a temp $HOME with
# this clone as the stack source; gh and ssh-add are stubbed, and `ppm install` / `ppm file adopt` only do what stow would. No network.
# Needs the kernel (anfs-io/system) beside this one (a job's kernel), or $ANFS_REPO.
# Run: bats packages/git/tests/onboard.bats

# not <command> [args...]: succeeds when the command fails. A bare `! command` fails a test only as
# its last line (bash's errexit ignores a negated command); a call to not fails it anywhere.
not() { ! "$@"; }

unset ANFS_WORK ANFS_WORK_SAID  # a person's ANFS_WORK never reaches a test (lib/anfs/work.sh)

bats_require_minimum_version 1.5.0

setup() {
  local stack tools="$BATS_TEST_TMPDIR/tools" t repo=""
  stack="$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)"
  for t in "${ANFS_REPO:-}" "$stack/../kernel"; do
    [[ -n "$t" && -x "$t/distro/bin/anfs" ]] && { repo="$(cd "$t" && pwd)"; break; }
  done
  [[ -n "$repo" ]] || skip "the anfs repo is not beside this one (set ANFS_REPO)"
  ANFS="$repo/distro/bin/anfs"

  export HOME="$BATS_TEST_TMPDIR/home"
  STUBS="$HOME/stubs" ST="$HOME/stub-state"
  SOURCES="$HOME/.local/share/anfs/sources"
  INSTALLED="$HOME/.local/state/ppm/installed"
  mkdir -p "$HOME/.local/lib" "$HOME/.local/bin" "$HOME/.config/anfs" "$STUBS" "$ST" "$tools" "$SOURCES/anfs" "$INSTALLED/anfs"
  # the installed anfs: a distro tree of the test's own, its lib core's and its bin anfs the real
  # one, bin/ppm the stub below (anfs runs its own ppm: core's lib/anfs/paths.sh, anfs_tool_bin)
  local d="$BATS_TEST_TMPDIR/distro"
  mkdir -p "$d/bin" "$d/lib"
  ln -s "$repo/distro/lib/anfs" "$d/lib/anfs"
  ln -s "$repo/distro/lib/ppm" "$d/lib/ppm"
  ln -s "$repo/distro/bin/anfs" "$d/bin/anfs"
  ln -s "$HOME/.local/bin/ppm" "$d/bin/ppm"
  export ANFS_LIB="$d/lib/anfs"
  # core's tree (anfs's own package.yml: the packages and repo steps) is the repo beside this one
  export ANFS_CORE_DIR="$repo"
  ln -s "$stack" "$SOURCES/anfs/extensions"

  # Only bash (the floor) and yq from wherever they are; the rest from the system dirs, which hold
  # no gh, op or fnox. A real one on PATH would be run for real.
  for t in bash yq; do ln -s "$(command -v "$t")" "$tools/$t"; done
  # ppm puts Homebrew on PATH when brew is not there (brew_env), and with it whatever is
  # installed: a brew that is found keeps the PATH as it is
  printf '#!/bin/sh\nexit 0\n' > "$tools/brew"
  chmod +x "$tools/brew"
  export PATH="$STUBS:$tools:/usr/bin:/bin:/usr/sbin:/sbin"

  unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME
  unset SSH_CONNECTION SSH_AUTH_SOCK GH_TOKEN OP_SERVICE_ACCOUNT_TOKEN ANFS_JSON
  export ANFS_LOG=off ANFS_TABLE=tsv GIT_CONFIG_NOSYSTEM=1

  # the machine's list starts empty; the tool's own list is the organisation anfs with this clone
  # as its source extensions (sources/anfs/extensions)
  printf 'organizations: {}\n' > "$HOME/.config/anfs/machine.yml"
  printf 'organizations:\n  anfs:\n    resolve: auto\n    sources:\n      anfs: {origin: "https://example.invalid/anfs-io/.anfs"}\n      extensions: {origin: "%s"}\n' "$SOURCES/anfs/extensions" > "$BATS_TEST_TMPDIR/machine.yml"
  export ANFS_MACHINE_DEFAULT="$BATS_TEST_TMPDIR/machine.yml"
  for t in bash zsh fish sh dash; do touch "$INSTALLED/anfs/$t.yml"; done

  # a repo onboard starts is named for this machine's user: never user (anfs-xyil); it is that
  # organisation's default source, at sources/<org>/anfs
  MEALIAS=$(id -un)
  USER_REPO="$SOURCES/$MEALIAS/anfs"
  ME=(-y --name "Ada L" --email ada@example.com)
  PPMLOG="$ST/ppm.log" GHLOG="$ST/gh.log"
  : > "$PPMLOG"; : > "$GHLOG"

  # ppm: the real one for the plumbing. install records the package and links what onboard
  # relies on; file adopt moves the file into the package and links it back, as the real one does.
  cat > "$HOME/.local/bin/ppm" <<SH
#!/bin/bash
if [ "\$1" = __onboard ] || [ "\$1" = list ]; then exec "$repo/distro/bin/ppm" "\$@"; fi
echo "\$*" >> "$PPMLOG"
case "\$1 \$2" in
  "file adopt")
    dest="$SOURCES/\${3%%/*}/anfs/packages/\${3#*/}/home/\${4#$HOME/}"
    mkdir -p "\${dest%/*}" && mv "\$4" "\$dest" && ln -s "\$dest" "\$4" ;;
  install\ *)
    shift
    by=""
    for arg in "\$@"; do
      [ "\$by" != next ] || { by="\$arg"; continue; }
      case "\$arg" in --by) by=next; continue ;; -*) continue ;; esac
      mkdir -p "$INSTALLED/\${arg%%/*}"
      touch "$INSTALLED/\$arg.yml"
      case "\$arg" in
        anfs/1password) mkdir -p "$HOME/.local/lib/vsm.d" && ln -sfn "$SOURCES/anfs/extensions/packages/1password/home/.local/lib/vsm.d/1password" "$HOME/.local/lib/vsm.d/1password" ;;
      esac
    done ;;
esac
SH
  chmod +x "$HOME/.local/bin/ppm"

  cat > "$STUBS/ssh-add" <<SH
#!/bin/bash
[ -s "$ST/agent-keys" ] || { echo "The agent has no identities."; exit 1; }
cat "$ST/agent-keys"
SH
  chmod +x "$STUBS/ssh-add"

  # gh: signed in; keys on the account are the lines of $ST/gh-keys; `repo create --source D
  # --push` makes a bare repo, adds it as origin and pushes
  cat > "$STUBS/gh" <<SH
#!/bin/bash
echo "\$*" >> "$GHLOG"
case "\$1 \$2" in
  "auth status") exit 0 ;;
  "auth token") echo gho_stubtoken ;;
  "api user") echo octo ;;
  "ssh-key list") cat "$ST/gh-keys" 2>/dev/null; exit 0 ;;
  "ssh-key add") printf 'host\t' >> "$ST/gh-keys"; cat >> "$ST/gh-keys" ;;
  "repo create")
    while [ \$# -gt 0 ]; do [ "\$1" = --source ] && dir="\$2"; shift; done
    git init -q --bare "$ST/remote.git"
    git -C "\$dir" remote add origin "$ST/remote.git"
    git -C "\$dir" push -q -u origin HEAD ;;
  *) exit 1 ;;
esac
SH
  chmod +x "$STUBS/gh"
}

# The machine's list's first organisation, as "<name> <its origin> <its default source's origin>"
first_source() { yq -r '.organizations | to_entries | .[0] | .key + " " + (.value.origin // "-") + " " + (.value.sources.anfs.origin // "-")' "$HOME/.config/anfs/machine.yml"; }

installed() { local p; for p in "$@"; do touch "$INSTALLED/anfs/$p.yml"; done; }

# A real public key, labelled <name>
pubkey() {
  ssh-keygen -q -t ed25519 -N "" -C "$1" -f "$ST/key-$1" >/dev/null
  cat "$ST/key-$1.pub"
}

onboard() { run "$ANFS" setup --steps "$@" </dev/null; }
col() { awk -F'\t' -v s="$1" -v c="$2" '$1 == s { print $c }' <<< "$output"; }
state() { col "$1" 3; }
order() { awk -F'\t' 'NF >= 3 && $3 ~ /^(ok|todo|optional|skip|n\/a)$/ { printf "%s ", $1 }' <<< "$output"; }

@test "not installed: bitwarden, git, ssh and vsm are on offer (1password offers nothing), and bring no steps" {
  onboard --check
  [[ "$(col packages 4)" == "on offer: anfs/bitwarden anfs/git anfs/ssh anfs/vsm (--install)" ]]
  [ "$(order)" = "shell packages repo " ]
}

@test "the steps of git and ssh, dependencies first (git depends on ssh), then as their before and after give (your name first: ssh's key is after it); 1password installed brings none" {
  installed git ssh 1password
  onboard --check
  [ "$(order)" = "shell packages identity key access github repo publish " ]
  [ "$(col github 2)" = anfs/git ]
  [ "$(col key 2)" = anfs/ssh ]
}

@test "--key op is no kind any more" {
  installed ssh
  onboard -y key --key op
  [ "$status" -eq 64 ]
  [[ "$output" == *"--key is agent, existing, local or skip"* ]]
}

@test "git and ssh: identity, a key, GitHub, and a repo published to it" {
  installed git ssh
  onboard "${ME[@]}" --key local --repo new
  [ "$status" -eq 0 ]

  [ "$(git config --global user.name)" = "Ada L" ]
  [ "$(git config --global user.email)" = ada@example.com ]
  [ ! -e "$HOME/.gitconfig" ]
  # The config moved into the repo's git package and is linked back
  [ -L "$HOME/.config/git/config" ]
  [ -f "$USER_REPO/packages/git/home/.config/git/config" ]

  [ -f "$HOME/.ssh/id_ed25519.pub" ]
  grep -qF "$(awk '{print $2}' "$HOME/.ssh/id_ed25519.pub")" "$ST/gh-keys"

  grep -q "^repo create octo/.anfs --private --source $USER_REPO --remote origin --push" "$GHLOG"
  [ "$(first_source)" = "$MEALIAS octo git@github.com:octo/.anfs.git" ]
  # the repo names itself in its own declaration (its GitHub owner is octo, its name the label)
  [ "$(yq -r '.name + " " + (.sources | to_entries | .[0] | .key + " " + .value.origin)' "$USER_REPO/organization.yml")" = "$MEALIAS anfs .anfs" ]
  "$ANFS" source pull "$MEALIAS/anfs" </dev/null >/dev/null 2>&1 || true
  [ "$(readlink "$HOME/.config/anfs/organizations/$MEALIAS.yml")" = "$USER_REPO/organization.yml" ]
  [ -z "$(git -C "$USER_REPO" status --porcelain)" ]
  [ "$(git -C "$ST/remote.git" rev-list --count HEAD)" = "$(git -C "$USER_REPO" rev-list --count HEAD)" ]

  for step in identity key github repo publish; do
    [ "$(state "$step")" = ok ] || { echo "$step: $(state "$step")"; false; }
  done
}

@test "a rerun does nothing" {
  installed git ssh
  onboard "${ME[@]}" --key local --repo new
  [ "$status" -eq 0 ]
  cp "$PPMLOG" "$ST/ppm.before"
  local keys commits
  keys=$(wc -l < "$ST/gh-keys") commits=$(git -C "$USER_REPO" rev-list --count HEAD)

  onboard -y
  [ "$status" -eq 0 ]
  cmp "$PPMLOG" "$ST/ppm.before"
  [ "$(wc -l < "$ST/gh-keys")" = "$keys" ]
  [ "$(git -C "$USER_REPO" rev-list --count HEAD)" = "$commits" ]
  [ "$(grep -c '^repo create' "$GHLOG")" = 1 ]
}

@test "--repo local keeps the repo off GitHub, and a later --repo new publishes it" {
  installed git ssh
  onboard "${ME[@]}" --key local --repo local
  [ "$status" -eq 0 ]
  not grep -q "^repo create" "$GHLOG"
  [[ "$(col publish 4)" == *"on this machine only"* ]]

  onboard -y --repo new publish
  [ "$status" -eq 0 ]
  [ "$(first_source)" = "$MEALIAS octo git@github.com:octo/.anfs.git" ]
}

@test "a repo you have, listed by its own alias: your git config goes into that repo, not 'user'" {
  installed git ssh
  local mine="$HOME/mine"
  mkdir -p "$mine/packages/anfs/home/.config/anfs"
  printf 'version: 0.1.0\n' > "$mine/packages/anfs/package.yml"
  printf 'name: mine\nsources:\n  anfs: {origin: .anfs}\n' > "$mine/organization.yml"
  git -C "$mine" init -q
  git -C "$mine" add -A
  git -C "$mine" -c user.name=t -c user.email=t@t commit -qm init
  onboard "${ME[@]}" --key local --repo "$mine"
  [ "$status" -eq 0 ]
  grep -qx "install --by manual -f mine/anfs" "$PPMLOG"
  grep -q "^file adopt mine/git " "$PPMLOG"
  not grep -q "user/" "$PPMLOG"
  [ -f "$mine/packages/git/home/.config/git/config" ]
  [ ! -e "$USER_REPO" ]
  [ "$(state publish)" = ok ]
}

@test "identity alone: git is told, in ~/.config/git where a package can own it" {
  installed git
  onboard "${ME[@]}" identity
  [ "$(git config --global user.name)" = "Ada L" ]
  [ -f "$HOME/.config/git/config" ]
  [ ! -e "$USER_REPO" ]
  [ ! -s "$PPMLOG" ]
}

@test "-y cannot make up a name" {
  installed git
  onboard -y identity
  [ "$status" -eq 64 ]
  [[ "$output" == *"--name"* ]]
}

@test "identity's questions: an email that is none is refused; -y takes git's half as the default" {
  installed git
  onboard -y --name "Ada L" --email not-an-email identity
  [ "$status" -eq 64 ]
  [[ "$output" == *"--email is not 'not-an-email'"* ]]
  git config --global user.name "Ada L"
  onboard -y --email ada@example.com identity
  [ "$(state identity)" = ok ]
  [ "$(git config --global user.email)" = ada@example.com ]
}

@test "the questions are anfs setup's options: --name, --email, --key, --authorize" {
  run "$ANFS" setup --steps --help
  [[ "$output" == *"--name <NAME>"*"--email <EMAIL>"* ]]
  [[ "$output" == *"--key <KIND>"*"(local, existing,"*"agent, skip)"* ]]
  [[ "$output" == *"--authorize <FINGERPRINT>"* ]]
}

@test "a forwarded agent's key is used as it is: none is made on this machine" {
  installed git ssh
  pubkey laptop > "$ST/agent-keys"
  onboard "${ME[@]}" --key agent --repo local
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.ssh/id_ed25519" ]
  grep -qF "$(awk '{print $2}' "$ST/key-laptop.pub")" "$ST/gh-keys"
  [[ "$(col key 4)" == *"(agent)" ]]
}

@test "access: agent keys are offered in an ssh session, and -y alone adds none" {
  installed ssh
  local a b
  a=$(pubkey laptop) b=$(pubkey phone)
  printf '%s\n%s\n' "$a" "$b" > "$ST/agent-keys"
  mkdir -p "$HOME/.ssh"
  echo "$a" > "$HOME/.ssh/authorized_keys"
  export SSH_CONNECTION="10.0.0.1 1 10.0.0.2 22"

  onboard --check
  [ "$(state access)" = optional ]
  [[ "$(col access 4)" == "1 agent key(s) not in authorized_keys"* ]]

  onboard -y access
  [ "$(wc -l < "$HOME/.ssh/authorized_keys" | tr -d ' ')" = 1 ]
}

@test "access: --authorize adds the named key once" {
  installed ssh
  local a b fp
  a=$(pubkey laptop) b=$(pubkey phone)
  printf '%s\n%s\n' "$a" "$b" > "$ST/agent-keys"
  export SSH_CONNECTION="10.0.0.1 1 10.0.0.2 22"
  fp=$(ssh-keygen -lf "$ST/key-phone.pub" | awk '{print $2}')

  onboard -y --authorize "$fp" access
  [ "$(cat "$HOME/.ssh/authorized_keys")" = "$b" ]
  [ "$(stat -f %Lp "$HOME/.ssh/authorized_keys" 2>/dev/null || stat -c %a "$HOME/.ssh/authorized_keys")" = 600 ]

  onboard -y --authorize all access
  [ "$(wc -l < "$HOME/.ssh/authorized_keys" | tr -d ' ')" = 2 ]
  onboard -y --authorize all access
  [ "$(wc -l < "$HOME/.ssh/authorized_keys" | tr -d ' ')" = 2 ]
  [ "$(state access)" = ok ]
}

@test "access: outside an ssh session the agent's keys are not offered" {
  installed ssh
  pubkey laptop > "$ST/agent-keys"
  onboard -y --authorize all access
  [ "$(state access)" = "n/a" ]
  [ ! -e "$HOME/.ssh/authorized_keys" ]
}

@test "vsm: its backends are the packages the sources declare (meta.vsm.backend), installed when picked" {
  installed vsm
  ANFS_TEST_TERMINAL=1 run "$ANFS" setup --steps backend <<< '1'
  # by their titles: a newcomer knows 1Password and Bitwarden, not their packages
  [[ "$output" == *"Which password managers do you use?"*"1) 1Password"*"2) Bitwarden"*"3) Neither (or not now)"* ]]
  [[ "$output" != *"1) anfs/"* ]]
  grep -qx "install --by manual anfs/1password" "$PPMLOG"
  [ "$(state backend)" = ok ]
  [[ "$(col backend 4)" == "1password (next: vsm init, your accounts)" ]]
  : > "$PPMLOG"
  onboard -y backend
  [ "$(state backend)" = ok ]
  not grep -q install "$PPMLOG"
}

@test "vsm: -y alone picks no backend" {
  installed vsm
  onboard -y backend
  [ "$(state backend)" = todo ]
  not grep -q "install" "$PPMLOG"
}

@test "vsm: --collect offers both backends (any of them); a pick's steps (bitwarden) are asked, nothing installed, the secret not written" {
  installed vsm
  # Passwords first here (your repo, anfs's own, comes last): both, then Bitwarden's; the repo: skip
  ANFS_TEST_TERMINAL=1 run "$ANFS" setup --steps --collect <<< $'1 2\nada@example.com\ny\nuser.ab12-cd\ns3cr3t\n\n4\n'
  [ "$status" -eq 0 ]
  local f="$HOME/.config/anfs/answers.yml"
  [ "$(yq -r '.answers.backend | join(" ")' "$f")" = "anfs/1password anfs/bitwarden" ]
  [ "$(yq -r '.answers."bitwarden-email"' "$f")" = ada@example.com ]
  [ "$(yq -r '.answers."bitwarden-unattended"' "$f")" = yes ]
  [ "$(yq -r '.answers."bitwarden-client-id"' "$f")" = user.ab12-cd ]
  [ "$(yq -r '.answers."bitwarden-folder"' "$f")" = "$(id -un)-dev" ]
  [ "$(yq -r '.left_out | join(" ")' "$f")" = bitwarden-client-secret ]
  not grep -q s3cr3t "$f"
  [[ "$output" != *s3cr3t* ]]
  not grep -q install "$PPMLOG"
}

@test "vsm: applying both backends installs both; bitwarden's step is still a stub (by hand: bitwarden login)" {
  installed vsm
  onboard -y --repo skip --backend anfs/1password --backend anfs/bitwarden --bitwarden-email ada@example.com
  grep -qx "install --by manual anfs/1password anfs/bitwarden" "$PPMLOG"
  [ "$(state backend)" = ok ]
  [ "$(state bitwarden)" = optional ]
  [[ "$(col bitwarden 4)" == "Bitwarden onboarding: not applied yet (bitwarden login, then bitwarden unlock)"* ]]
}

@test "github and publish are confirm questions: --github and --publish, no skips the step" {
  installed git ssh
  run "$ANFS" setup --steps --help
  [[ "$output" == *"--github <YES|NO>"* && "$output" == *"--publish <YES|NO>"* ]]
  onboard "${ME[@]}" --key local --repo new --github no --publish no
  [ "$status" -eq 0 ]
  [ "$(state github)" = skip ]
  [ "$(state publish)" = skip ]
  not grep -q "^repo create" "$GHLOG"
  not grep -q "^ssh-key add" "$GHLOG"
  [ ! -L "$HOME/.config/git/config" ]
}

@test "-y with no terminal and not signed in to GitHub: github is skipped with a next: line, and the walk goes on" {
  installed git ssh
  # gh: signed in to nothing
  printf '#!/bin/bash\necho "$*" >> "%s"\n[ "$1 $2" != "auth status" ] || exit 1\nexit 1\n' "$GHLOG" > "$STUBS/gh"
  onboard "${ME[@]}" --key local --repo local
  [ "$status" -eq 0 ]
  [ "$(state github)" = skip ]
  [[ "$(col github 4)" == *"needs a browser"* ]]
  [[ "$output" == *"next: gh auth login --web"*"then anfs setup github"* ]]
  not grep -q "^auth login" "$GHLOG"
  [ "$(state repo)" = ok ]
  [ "$(state publish)" = ok ]
}

@test "--collect follows depends: picking git brings ssh's key question, asked first, once" {
  onboard --collect -y -v --install anfs/git -o "$ST/a.yml"
  [ "$status" -eq 0 ]
  [ "$(yq -r '.answers.key' "$ST/a.yml")" = local ]
  [ "$(yq -r '.answers.github' "$ST/a.yml")" = yes ]
  [ "$(yq -r '.answers.publish' "$ST/a.yml")" = yes ]
  # dependencies first: ssh's key before git's questions (repo after github: its before:)
  [ "$(yq -r '.answers | keys | join(" ")' "$ST/a.yml")" = "install key github repo publish" ]
  [ "$(grep -c '(key, anfs/ssh)' <<< "$output")" = 1 ]
  not grep -q install "$PPMLOG"
}

@test "--answers -n: each step and install said, with its claims; nothing done, nothing installed" {
  onboard --collect -y --install anfs/git --name "Ada L" --email ada@example.com -o "$ST/a.yml"
  [ "$status" -eq 0 ]
  echo 'left_out: [bitwarden-client-secret]' >> "$ST/a.yml"
  onboard --answers "$ST/a.yml" -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"would install: ppm install --by manual anfs/git, claiming:"* ]]
  [[ "$output" == *"anfs/ssh  by: dep:anfs/git"*"anfs/git  by: manual"* ]]
  [[ "$output" == *"anfs/ssh (not installed: installed first, then its steps run)"*"== key"*"key: local"* ]]
  [[ "$output" == *"anfs/git (not installed"*"== identity"*"name: Ada L"*"== github"*"github: yes"* ]]
  [[ "$output" == *"would start your repo at"* ]]
  [[ "$output" == *"nothing done"* ]]
  [ ! -s "$PPMLOG" ]
  [ ! -s "$GHLOG" ]
  [ ! -e "$USER_REPO" ]
  [ -z "$(git config --global user.name || true)" ]
}

@test "a newcomer's --collect: no tool names nor ids in what is asked or said back; Neither skips the password managers" {
  installed git ssh vsm
  # gh: signed in to nothing, so GitHub is asked
  printf '#!/bin/bash\necho "$*" >> "%s"\nexit 1\n' "$GHLOG" > "$STUBS/gh"
  # name, email; key: Enter; GitHub: n; repo: Enter; publish: Enter; password managers: Neither
  ANFS_TEST_TERMINAL=1 run "$ANFS" setup --steps --collect -o "$ST/a.yml" <<< $'Ada L\nada@example.com\n\nn\n\n\n3\n'
  [ "$status" -eq 0 ]
  echo "$output" > "$ST/out"
  [[ "$output" == *"About you (1 of 4)"*"What is your full name?"*"Your keys and GitHub (2 of 4)"*"Which SSH key"*"Connect this computer to your GitHub account?"* ]]
  [[ "$output" == *"Your settings (3 of 4)"*"Where should your settings be kept?"*"Keep your git settings with your other settings?"* ]]
  [[ "$output" == *"Which password managers do you use?"*"3) Neither (or not now)"* ]]
  # everything a newcomer reads, but the command to run next
  not grep -nE '\b(anfs|ppm|vsm|fnox|psm)\b|stack/|core/' <(grep -v '^next: ' "$ST/out")
  [ "$(yq -r '.answers.backend | join(" ")' "$ST/a.yml")" = none ]
  [ "$(yq -r '.answers.github' "$ST/a.yml")" = no ]
  # applying none: no backend installed, the step skipped
  onboard -y --repo skip --github no --publish no --key skip "${ME[@]:1}" --backend none backend
  [ "$(state backend)" = skip ]
  not grep -q "^install" "$PPMLOG"
}

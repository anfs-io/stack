# fnox — the owner of this machine's secrets

fnox resolves secrets (1Password through `op`, and other stores) and hands them to the one
command that needs them. Nothing here exports a secret into an interactive shell. ADR anfs-001
(§4 "fnox", anfs-io/docs) is the design; this file is how it is built.

## Layout

```
package.yml
install.sh                           the ppm callback that keeps $XDG_STATE_HOME/fnox/wraps (declared wraps)
home/.config/fnox/config.toml        settings for every host: [daemon]; no secrets
home/.config/sh/20-tools/fnox.sh     the generated config (with imports.d/), fnox_wrap, the declared wraps,
                                     fnox.loaded; fnox activate $ANFS_SHELL, its completion, fconf (bash and zsh)
home/.config/mise/conf.d/fnox-tool.toml   fnox from mise (latest); not fnox.toml (Precedence 5)
tests/wrap.bats                      fnox.sh under bash 5.2+ and zsh, with a stub fnox
tests/wraps.bats                     the declared wraps: install.sh's rebuild and callback (a fake tracker
                                     and sources), fnox.sh reading the file, stack's declarations
tests/scope.bats                     fnox_wrap's prefix against a project's value, with the real fnox
tests/precedence.bats                fnox's precedence and its prompt hook, with the real fnox
tests/profiles.bats                  fnox's profiles (why the prefix and not a profile per command)
tests/values.bats                    the values file (secrets.toml) on vsm's providers, a higher source's replacing a lower one's, with the real fnox
tests/cache.bats                     the daemon's cache: lifetimes, what fetches again, which daemon (the real fnox, a stub op)
```

The shell file is in `20-tools/` because fnox comes from mise, activated in `00-env/` (anfs/ppm's
`sh/00-env/mise.sh`), and the rcs load band-major: every `00-env/` file before any `20-tools/` one.
The secrets model's guard is still this package's `config.toml`, not `command -v fnox`
(`fnox_wrap` asks for fnox at call time); only the activation and the completion, at the end of the
file, need fnox on PATH.

## The secrets model

**Layers.** Where a secret is declared decides where it applies:

| Layer | File | Shipped by | Applies |
|---|---|---|---|
| source | `~/.config/fnox/secrets.toml`: the values file | the person's source's layer of this package (`<source>/packages/fnox/home/.config/fnox/secrets.toml`) | everywhere on the host, to the commands the packages declare (`meta.fnox.wrap`) |
| project | `fnox.toml` in a directory or a parent (`opm link` writes one) | the project or space | that tree; wins over a values file on the same key |
| global settings | `~/.config/fnox/config.toml` | this package | `[daemon]` and comments only |
| generated | `$XDG_STATE_HOME/fnox/imports.d/<tool>.toml` (`vsm.toml`: a provider per account) | a tool, never the person | everywhere, imported after the values files |

The values file has a standard name: one source per OS user holds it (a second organisation is
another OS user, with its own `~/.config`), so no source name is needed (anfs-dev
`units/secrets.md`, decision 5). Two sources that both ship it (only while anfs is developed) are
ppm's layering: the higher source's file is linked, and replaces the lower one's whole, names not
merged (`tests/values.bats`). `vsm secret add` writes entries into it in the person's checkout,
changing nothing else in the file (anfs/vsm's README). It holds `[secrets]` only, every secret with `provider = "<account>"` (the account's
provider, named after the account in vsm's `accounts.yml`) and `env = "exec"`, and no
`[providers.*]`: the providers come from vsm's `imports.d/vsm.toml` (`tests/values.bats`). The
source's layer (`<source>/packages/fnox`, a package.yml with `version` and `author`) has no
`depends: [fnox]`: a layer depending on its own name is a cycle.

**Precedence** (fnox 1.52, each rule a case in `tests/precedence.bats`):

1. **Every secret names its provider.** A secret with no `provider` resolves through the only
   provider when exactly one is configured. With two anywhere in what applies (a project's
   `fnox.toml`, or vsm's providers in `imports.d/`), it resolves through neither: `fnox get` warns
   "not found" and exits 0, `--if-missing error` exits 1, `fnox exec` leaves it out.
   `default_provider` in any imported file would pick one; we name the provider instead.
2. **The same name in two places:** a project's `fnox.toml` (or a nearer directory's) beats the
   person's files; between the generated config's imports, **the first import wins** (the glob's
   order: `config.toml`, the other `~/.config/fnox/*.toml` by name, then `imports.d/`), for
   top-level and profile secrets alike.
3. **A project's `[providers.<name>]` replaces the global provider of that name for every secret
   in its tree**, the person's included, even with another type. Recorded for vsm's spaces: a
   project must not name a provider after an account unless it means to redirect it.
4. **The prompt hook** (`fnox activate`, a precmd hook in zsh, `PROMPT_COMMAND` in bash) resolves,
   on entering a directory, every secret there with the default `env` (true): one provider fetch
   each time the directory's config changes or the tree is entered again. It never resolves
   `env = "exec"` or `env = false` secrets. So `env = "exec"` on every person's secret is what
   keeps a `cd` from asking 1Password. A top-level `env = "exec"` in any imported file would make
   it the default for every file, projects' included (tested); the shipped `config.toml` has none,
   so a project that relies on the hook exporting keeps it. Values files set it per secret.
5. **fnox reads any `fnox.toml` where it runs.** A mise file named `fnox.toml` in
   `~/.config/mise/conf.d/` is read as a project config: every fnox command there fails ("unknown
   field `tools`"), the prompt hook warns at each prompt, and a wrapped command runs without its
   secrets. So this package's mise file is `conf.d/fnox-tool.toml` (mise reads every `*.toml`
   there; the same case checks both).

**The generated config.** fnox reads one global config, `$FNOX_CONFIG_DIR/config.toml`, and its
`import` takes explicit paths (no globs; a missing file is an error). So `fnox.sh` writes
`$XDG_STATE_HOME/fnox/config.toml`, an `import` of the shipped `config.toml`, every other
`~/.config/fnox/*.toml`, then every `$XDG_STATE_HOME/fnox/imports.d/*.toml` (dangling links
skipped), and exports
`FNOX_CONFIG_DIR=$XDG_STATE_HOME/fnox`. It compares before writing, so a shell start with nothing
changed is a glob and a file read. A new values file reaches the next shell (or `zsrc`).
`imports.d/` is this package's drop-in directory for config a tool generates: STATE, so the
person's files stay in `~/.config/fnox/`. anfs/vsm writes `vsm.toml` there, one
`[providers.<account>]` per account in its `accounts.yml`, the only providers the values files
name; two providers of different names from two files both load (fnox 1.52, checked).
Imported files carry everything: `[daemon]`, providers, secrets (fnox 1.52, checked).

**The daemon** caches resolved values (`[daemon] enabled`, `idle_timeout` in `config.toml`). A
daemon resolves with the global config of the environment that started it, not the caller's: one
started without `FNOX_CONFIG_DIR` answers a name it does not know with nothing, and exit 0. So
`fnox.sh` also exports `FNOX_DAEMON_SOCKET_DIR=$XDG_STATE_HOME/fnox/daemon`: daemons started from
these shells listen there, and ones started elsewhere (no `FNOX_CONFIG_DIR`) keep fnox's default
socket. A changed values file is picked up by a running daemon; `fnox daemon stop` discards the
cache.

**The cache** (fnox 1.52, `tests/cache.bats`; anfs-dev `units/secrets/03-values/log.md`):
- With no lifetime set, a value is kept until the daemon exits (`idle_timeout`, 8h here, fnox's
  default too, and `VSM_CACHE_TTL`'s: so vsm's lifetime decides, not the daemon exiting first;
  `tests/cache.bats` pins the pair). `cache_ttl` on a provider is sliding (each read restarts it), `max_cache_ttl`
  absolute from the fetch; either expiring means the next read fetches. Both are fnox's keys on
  any provider (and `[daemon]`, and a secret); vsm writes them on the providers it generates
  (`VSM_CACHE_TTL`, default 8h; `VSM_MAX_CACHE_TTL`; an account's own in `accounts.yml`). A value
  fnox does not take (`0s`, `1w`, `30min`) fails every call through the daemon, so vsm checks it.
- Entries are keyed on the config set (a directory with a project `fnox.toml` has its own: the
  first wrapped run in each project fetches), on the config files' content (an edit, or vsm
  rewriting its providers, fetches everything once), and on every `FNOX_*` variable of the caller
  (`FNOX_SHELL` included). Not on other variables, nor on a file's mtime. A project's secrets
  and the person's used in it are fetched once per project: accepted (anfs-dev
  `units/vsm/04-secret/plan.md`, 3.3), `share_across_commands` and `socket_scope = "user"` not
  tried.
- `socket_scope = "context"` (the default): `--if-missing`, a profile or `--no-defaults` select
  another daemon. The wrapper's `get --if-missing error` is not the daemon `fnox daemon status`
  shows, nor the prompt hook's: `fnox --if-missing error daemon status --verbose` is the
  wrapper's.

**Declared wraps.** A package says which variables its command reads in its `package.yml`
(`meta` is free-form, ppm never reads it; core's AGENTS.md, package.yml):

```yaml
meta:
  fnox:
    wrap:
      pi: [ANTHROPIC_API_KEY, NVIDIA_API_KEY, OPENAI_API_KEY]
```

- Keys are commands, values every variable the command can read, not only what this person has:
  a variable no file declares is skipped quietly, and costs no `get`. One package may wrap several
  commands; two packages (or two layers of one, `rjayroach/pi` over `anfs/pi`) that wrap the same
  command add up.
- A command is letters, digits, `-` and `_` (it becomes a shell function); a variable is
  `[A-Z_][A-Z0-9_]*` with no `__` (the prefix's separator). Anything else is a warning naming the
  package, and that entry is left out.
- `install.sh` registers `fnox_ppm_changed` with ppm (`anfs_callback_register ppm`), which after
  every `ppm install` and `ppm remove` run rebuilds `$XDG_STATE_HOME/fnox/wraps` from every
  installed layer's `meta.fnox.wrap` as ppm gives it (`ppm_installed_meta fnox.wrap`, ppm's
  library in its process: each layer's `package.yml` found among its organisation's sources by
  the resolver ppm has loaded; never ppm's records read here). Merged per command, variables sorted and unique, written whole
  (temp file, `mv`). `post_install` rebuilds too, so installing fnox wraps what is there;
  `post_remove` deletes the file.

  ```
  # generated by anfs/fnox from installed packages' meta.fnox.wrap; do not edit
  gh GH_TOKEN
  nvim AVANTE_ANTHROPIC_API_KEY
  pi ANTHROPIC_API_KEY NVIDIA_API_KEY OPENAI_API_KEY ...
  ```

- `fnox.sh`, after the generated config and before `fnox.loaded`, reads the file with builtins
  (no YAML, no fork for the file) and runs `fnox_wrap <command> <VAR>...` per line, for a command found at
  shell start; one installed later is wrapped by the next shell. No file: nothing wrapped, no error.
  The wrappers are made at this point of the rc, so a later snippet that defines a function of a
  wrapped command's name replaces the wrapper: define it before `20-tools/fnox.sh`, and the
  wrapper chains to it.
- Cost at shell start: the wraps themselves, about 1.1 ms a command (`fnox_wrap`'s `typeset -f`
  in a command substitution); reading the file adds under 1 ms. Four commands: 4–5 ms
  (`zsh -i -c exit` 14 → 19 ms, `bash -i` 17 → 22 ms; anfs-dev `units/secrets/02-declared/log.md`).

**A command whose work runs in a long-lived service** gets nothing from the wrapper there: the
service has the environment it was started with. opencode 2 is one (its CLI talks to `opencode
serve --service`, and the service reads the keys, a config's `{env:VAR}` included). The fix is
the package's, in a function the wrapper chains to (defined in `10-lib/`, before this package's
`20-tools/fnox.sh` wraps the name): `_fnox_wrap_run` sets `_fnox_wrapping=<command>` in the
subshell where it exported at least one value, so the function knows it may (re)start the
service with the keys, and never starts one without them. anfs/opencode's
`sh/10-lib/opencode.sh` starts the service when it is not running, restarts one it did not start
(its pid against `$XDG_STATE_HOME/opencode/fnox-service.pid`), saying so, and is tested in
`packages/opencode/tests`.

stack's declarations: `gh` (anfs/git),
`pi` (anfs/pi: every single-key provider in pi's `docs/providers.md`), `opencode` (anfs/opencode:
the providers of pi's list that opencode reads under the same name). `nvim` (avante's
`AVANTE_ANTHROPIC_API_KEY`) is declared by the package that ships avante (a content package, anfs-k0ski).

**fnox_wrap and fnox.loaded**, for a person's own wraps. `fnox_wrap <command> <VAR>...` stays
public, and `fnox.sh` ends with `anfs_hook_run --once fnox.loaded`, so a `90-local` snippet can wrap a
command by hand:

```sh
_my_secrets() { fnox_wrap terraform TF_TOKEN; }
anfs_hook_add fnox.loaded _my_secrets
```

`--once` calls a handler added after the run at once, so load order does not matter;
without this package the hook never runs and the command stays as it was. Wrapping a command
again adds the VARs it does not have yet (a VAR it has adds nothing), so a hand wrap adds to a
declared one; the wrapper and `_fnox_next_<command>` are made once. A package never does this: it
declares.

**A per-command value, by prefix.** For command `pi` and `ANTHROPIC_API_KEY`, the wrapper uses
`PI__ANTHROPIC_API_KEY` when a file declares it, else `ANTHROPIC_API_KEY`, and exports the value as
`ANTHROPIC_API_KEY` either way. The prefix is the command upper-cased with every other character
`_` (`claude-code`: `CLAUDE_CODE__`); the double underscore marks the name as ours, so it is never
a variable a tool reads itself (avante's `AVANTE_ANTHROPIC_API_KEY`). The most specific scope
wins first, then the prefix within a scope: inside a project whose `fnox.toml` declares
`ANTHROPIC_API_KEY`, pi gets the project's even when the person declares `PI__ANTHROPIC_API_KEY`;
a project's own `PI__…` beats its plain one. A prefixed name that is declared but does not
resolve warns and the command runs without the variable: the shared value is never used in its
place. fnox's profiles were tried for this and do not fit (`tests/profiles.bats`; anfs-dev
`units/secrets/01-contract/log.md`): a person's profile value beats a project's `fnox.toml`, and
a profile no file names is an error.

The wrapper, per call:

1. `fnox list --sources` (no provider is called): which names are declared, and the file each
   comes from. A file is the global scope when it is the generated config or one it imports
   (read from the generated config, no fnox), else a project's, ranked by its directory (nearer
   is longer; `.config/fnox.toml` counts as its parent). `tests/scope.bats` pins the format it
   reads: the `Source File` column of the header, and a path ending in `.toml`.
2. For each VAR, the name to use (above), or none when neither is declared: skipped quietly,
   with no `get`.
3. `fnox --if-missing error get <name>` for each chosen name, then
   `( export VAR=...; <next> "$@" )`, a subshell so the values never reach the interactive shell.
   `<next>` is the function the command was before (`_fnox_next_<command>`), else
   `command <command>`. It is not `fnox exec -- <next>`: exec runs a program, not a shell
   function, and its status cannot tell fnox failing from the command failing. A declared name
   that fails warns once per shell (`fnox check` says why) and the command runs without it;
   without fnox on PATH the command runs as it is.

Cost (fnox 1.52, plain values, 10 runs × 2): a command wrapped with two VARs starts in about
50 ms, about 15 ms each for the `list` and the two `get`s; a prefixed name costs nothing more,
since the listing already says what is declared. The listing is not cached: a cache would have to
follow every config file fnox finds from the current directory up, and 15 ms does not pay for
that risk.

Wrapped commands exist only in interactive shells. Scripts, GUI apps and `$EDITOR` launched by
another program get no secret; a script that needs one calls `fnox get` or `fnox exec` itself,
with the generated config: a values file read alone (`fnox --config <file>`) has no provider: the
providers come from vsm's `imports.d/vsm.toml` ("No providers configured"). A script that may
run before any shell (onboarding) sources `fnox.sh` in a child bash first, which writes the
generated config and points fnox at it, and activates nothing without `ANFS_SHELL`:

```bash
ANFS_SHELL='' "$BASH" --norc --noprofile -c \
  '. "$1" && exec fnox --if-missing error get GH_TOKEN' _ "$XDG_CONFIG_HOME/sh/20-tools/fnox.sh"
```

(anfs/git's `install.sh` and `git-account`.)

**Remote hosts** (ADR op-001, anfs/1password). The same values files are installed there and resolve
through `op` authenticated by the service account token anfs/1password's ssh hook forwards from a
linked directory. A service account cannot read a Private vault, so a secret in Private (say,
avante's key) resolves on the workstation only; the wrapper warns once and runs the command
without it.

## Invariants

1. No secret is exported into an interactive shell: package secrets are `env = "exec"` and reach
   a command through `fnox_wrap` only.
2. Never declare `OP_SERVICE_ACCOUNT_TOKEN` outside a directory `fnox.toml` (anfs/1password's AGENTS.md).
3. Never print a value while checking one: `fnox check`, `fnox list`, or a length,
   `fnox exec --only GH_TOKEN -- sh -c 'echo ${#GH_TOKEN}'`.
4. `fnox.sh` runs no fnox at load time.
5. `fnox set --global` writes to the generated file, which the next change of the list
   overwrites: change the values files instead.

## Checking

```sh
bats packages/fnox/tests                  # wrap.bats and wraps.bats stub fnox; the others run mise's fnox
fnox config-files                         # the generated config, then what it imports
printenv GH_TOKEN                         # empty in an interactive shell
cat ~/.local/state/fnox/wraps            # what the installed packages declare
type gh; anfs_hook_add --list fnox.loaded # the wrapper; who wrapped by hand
anfs_callback_list ppm                    # anfs/fnox fnox_ppm_changed
fnox exec --only GH_TOKEN -- sh -c 'echo ${#GH_TOKEN}'
```

fnox comes from mise at `latest`. `precedence.bats`, `scope.bats` and `profiles.bats` run the real
fnox (plain values and stub providers, no 1Password), so a fnox upgrade that changes a rule
fails them. `fnox exec --only` and the daemon's socket rules are still checked by hand.

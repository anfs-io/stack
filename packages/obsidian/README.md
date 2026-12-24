# obsidian

Obsidian for the terminal and the editor: the nvim plugin config (`oconf`), the `ob` and `cdi`
aliases on macOS, and `ovm`, the Obsidian Vault Manager.

## ovm

A vault is a directory of markdown documents with a `vault.yml` at its root: an Obsidian vault, a
plain tree, a git repo of docs. "Obsidian" is the name, not a restriction. Vaults are the entries
of the vaults home, `~/.local/share/ovm/vaults` (`OVM_VAULTS_HOME`; `~/vaults` while a machine's vaults are still at that old default), as spaces are the spaces home's: a directory there, or a link to one,
with a `vault.yml` (which carries the vault's id). `ovm ls` is the list, and a vault is named
by its entry. There is no registry and nothing to scan: removing a vault from ovm is removing its
entry. A command run in a directory with a `vault.yml` that is not in the vaults home says to link it
there.

A vault stored elsewhere (iCloud) is a link in the vaults home, declared in your repository's layer of
this package (`<your repo>/packages/obsidian/package.yml`), so `ppm install obsidian` makes it:

```yaml
links:
  - src: ~/Library/Mobile Documents/iCloud~md~obsidian/Documents/apex
    dest: .local/share/ovm/vaults/apex
    platforms: [macos]
```

On a machine without that path the entry is `missing src` (`ppm show obsidian`), and a link whose
target is gone is `unreachable` in `ovm list`, as is a vault that does not answer within
`OVM_PROBE_SECONDS`. The settings (`OVM_VAULTS_HOME`, `OVM_PROBE_SECONDS`) are documented in
`~/.config/ovm/ovm.env`; this machine's values go in `ovm.local.env` beside it
(`ovm config set OVM_VAULTS_HOME=~/notes`).

```bash
ovm new <name> [--no-plugins]         # create <name> in the vaults home and init it
ovm init [dir] [--no-plugins]         # make an entry of the vaults home a vault: vault.yml, a new id; in a
                                      # fresh vault our plugin settings and templates; then sync
ovm sync [vault...]                   # place the pinned plugins that are missing, enable them
ovm update [vault...]                 # bring the plugins there to the pinned versions
ovm list                              # VAULT ID STATUS (ok, unreachable, not a vault) PATH
ovm path [--dir] [vault-or-doc]       # a vault's path, or a document's by id (--dir: its directory)
ovm cd [vault-or-doc]                 # go there: a vault, or a document's directory
ovm docs [vault | vault/space | DIR]  # documents by their frontmatter id
                                      # --to <wsm space>: the vault spaces linked into it
                                      # --type=ADR, --space='anfs*': the list flags
ovm tasks [vault | vault/space | DIR] # open `- [ ]` tasks: SPACE FILE LINE TEXT; --to as docs
ovm show <id>
ovm validate vault [path...]          # documents against the vault's vocabulary (--strict: exit 1)
ovm mint [-n] [path...]               # give the documents with no id one (validate only reads)
```

`ovm cd` is a shell function (`~/.config/sh/20-tools/ovm.sh`, bash and zsh) through core's `_anfs_cd`,
like `wsm cd`: it goes where `ovm path --dir` says, a vault's directory or a document's, and with
no argument the vault you are in (outside one it fails and you stay put). It completes vault names.

### A workflow-ready vault

`ovm init` (and so `ovm new`) does more than write `vault.yml`. The commands follow psm's
convention: `sync` installs what is declared and missing, `update` refreshes what is there; with no
vault named, both work on every vault in the vaults home. Never over anything that is there:

- **The plugins** (`ovm sync`, and `init` does it too), at the versions `~/.local/lib/ovm/plugins.yml` pins: Templater
  (`templater-obsidian`), Shell commands (`obsidian-shellcommands`) and Meta Bind
  (`obsidian-meta-bind-plugin`). Each is its release's `main.js`, `manifest.json` and `styles.css`
  in `.obsidian/plugins/<id>/`, downloaded once from GitHub into `~/.cache/ovm/plugins/<id>/<version>/`
  (a cache: delete it any time) and checked against the pinned sha256s; a file that does not match
  is fetched again, and a download that does not match is refused ("checksum mismatch"; nothing of
  that plugin is placed). A plugin whose `manifest.json` is already in the vault is left as it is,
  whatever its version. A plugin placed is added to `.obsidian/community-plugins.json` (made when
  missing; the ids already there and their order kept; a file that is not a JSON array is not
  written, and init says so).
- **Their settings and our templates**, from `~/.local/lib/ovm/vault/`, copied by `init` only
  into a fresh vault (no `.obsidian/` yet), so they are yours from then on, and one you delete
  does not come back: Templater's `data.json` (templates in `_templates/`,
  `_templates/note.md` for every new note), Shell commands' (one command, `ovm-validate`: `ovm
  validate vault` in the vault's directory, its rows not ok and their counts in a notification), Meta Bind's (it skips
  `_templates/`), and `_templates/note.md` and `_templates/task-list.md` (a note with an id minted by
  Templater, `type: note` and its title; the task list adds a Meta Bind button that runs Shell
  commands' `ovm validate vault`, and a `## Tasks` list).
- **What no file can do**, said at the end, once per device and vault: open the vault in Obsidian and
  turn on community plugins (Obsidian keeps that switch outside the vault, so a vault with plugins
  opens in restricted mode until you click), and turn on Templater's "Trigger Templater on new file
  creation" (since Templater 2.24 that switch is per device too).

`ovm update` brings each plugin that is in the vault and older than its pin to the pin's
files (its `data.json` stays), leaves a newer one (you updated it in Obsidian) and names one that
is not there; it touches nothing else. Obsidian loads plugin code at start: quit it, or reload it
(Command palette: "Reload app without saving"), after `ovm update`. `init --no-plugins` writes `vault.yml`
and the settings and templates and downloads nothing (a plain-markdown vault, a machine offline).

Exit codes: 0 when everything is done or was; 69 when a download failed or ovm's files are missing
(`ppm install -f anfs/obsidian`): what could be done was, and `ovm sync` finishes it; 1 when
something is in the way (a directory where a template goes: nothing of the skeleton is copied).

**Bumping a pin**: change `version` in `plugins.yml`, run `packages/obsidian/tests/pins --print`
(it fetches the assets and prints their sha256s; the bats suite never reaches the network), put
them in, run it again without `--print`.

**Shell commands runs commands on this computer**, and Meta Bind buttons can run them from inside
a note. A vault that syncs (iCloud, git) carries its plugin settings: whoever can write to the
vault can add a command that runs when you click. ovm ships one command (`ovm validate vault`). Before
turning on community plugins in a vault you did not write, read
`.obsidian/plugins/obsidian-shellcommands/data.json`. Shell commands is desktop only: on a phone
Obsidian does not load it. A vault whose Shell commands `data.json` is its own keeps it: init does
not edit it, and prints how to add ovm's command by hand.

### vault.yml

The vault's own concerns only: where its spaces are, what to skip, and the vocabulary its
documents are checked against. `ovm init` writes it (the keys below it leaves commented out), and
never rewrites one beyond minting a missing id.

```yaml
id: fl24qptnnh                   # the vault's identity: do not change it
spaces_path: spaces              # the folder whose folders are the vault spaces (default spaces; . the root)
exclude: [_templates, "*/drafts"] # what docs and validate skip (.obsidian/, .trash/ always)
required: [type, id]             # keys every document's frontmatter must have (default [type, id])
kinds:                           # allowed values of `type`; each may require more keys
  note: {}
  decision: {required: [status]}
fields:                          # the value type of a frontmatter key
  status: [proposed, accepted, superseded]   # a list: one of these
  timestamp: datetime            # string, number, bool, date, datetime, list
tags: [idea, decision]           # allowed tags, frontmatter and inline; a/b is allowed by a (go always)
spaces:                          # per vault space (by its path): more of the same vocabulary
  product: {tags: [linker, wsm]}
  anfs/product: {required: [owner]}
```

- `exclude:` patterns are matched against each path relative to the vault's root, as bash's
  `[[ $path == $pattern ]]` (so `*` crosses `/`); a matching directory is skipped whole. Hidden
  names and `node_modules` are always skipped.
- For a document under vault space S (the deepest `spaces:` entry holding it: `anfs/product`
  before `anfs`), `required` and `tags` are the vault's and S's together; `kinds` and `fields`
  are the vault's with S's entries replacing those of the same name.
- `ovm validate vault` reports, per document (a row each, the validate group's THING RULE STATUS
  DETAIL, every finding a `warn`: exit 1 only with `--strict`; `--json` adds the file, the field
  and the fix): no or unclosed frontmatter, YAML that does not parse, a
  missing required key, a `type` that is not one of `kinds` (when there are any) or lacks what
  its kind requires, a field whose value is not of its type (`string`: any single value; `number`;
  `bool`; `date`, `YYYY-MM-DD`; `datetime`, ISO 8601 with a time; `list`; or one of a list of
  values), a tag in `tags:` or inline (`#tag`, outside code) that is not listed and has no listed
  ancestor (when any tag is listed; `go` is built in, always allowed, since `ovm tasks` and pjm
  give `#go` a meaning), and a duplicate id. And on
  `vault.yml` itself: an unknown key (the old `links:`, `profile:` and `items:` say what replaced
  them), a `spaces:` entry with no folder, an unknown field type, a `spaces_path` that is absolute,
  hidden or leaves the vault.
- `ovm mint [-n] [path...]` gives each document whose frontmatter has no id a new one, unique in
  the vault, as its frontmatter's last line (the other lines as they were; an id there is never
  changed). A document with no frontmatter, or one that does not parse, is left: validate says
  so. `-n`: the documents it would; `-v`: each, with its id. It was `ovm validate --fix`: validate
  only reads.

### Vault spaces and links.yml

A vault space is any folder under `spaces_path`, named by its path there: `<vault>/<path>`
(`apex/anfs/product`: the first part is always the vault), or `<space>` in the vault you are in.
`spaces_path: .` makes the folders at the vault's root the spaces. A space may hold another
(`anfs` and `anfs/product`), and both may be linked, into one wsm space too under different names.
A document's space (`ovm docs`' SPACE, `ovm tasks`' `space`) is the deepest vault space
links.yml links that holds it, else the first folder under `spaces_path`; a file directly in
`spaces_path` has none. Which vault spaces show up in which wsm spaces is neither the vault's business
nor wsm's: it is yours, in `~/.config/ovm/links.yml`. Your repository's layer of this package can
ship it; one machine's additions go in `links.local.yml` beside it (it adds links, it cannot take
one away).

```yaml
- vault: apex                 # an entry of the vaults home
  space: anfs/product         # a folder under that vault's spaces_path, by its path
  to: [anfs, lgat/tech]   # wsm space ids (wsm ls)
  as: apex                    # optional: the link's name in each wsm space (default: product)
```

ovm reads each wsm space's directory from `wsm ls --json` and puts a relative symlink there
(`lib/anfs/link.sh`), so the documentation sits next to the code it describes. `ovm space link`,
`unlink` and `remove` are what write the files: `links.yml` when it is a file of its own (or
missing), `links.local.yml` when `links.yml` is a link (shipped), and they say so. A pair only the
shipped file declares is edited there. A file that does not read (an entry without `to`, an
unknown key) stops every `ovm space` command and `docs --to` with 64, naming the entry; elsewhere
it is warned about and a document's space is then its first folder.

```bash
ovm space list [vault]                # the top-level spaces and the linked deeper ones:
                                      # SPACE TO AS STATUS LINK VAULT; the problems:
                                      # --status='missing,conflict,unknown,no folder,
                                      #   dangling,no vault,orphan'
ovm space add <space>                 # make the folder, and those above it (never writes vault.yml)
ovm space link <space> <wsm-space> [--as NAME]
ovm space unlink <space> [<wsm-space>]
ovm space remove <space>              # unlink it everywhere; the folder and its notes stay
ovm space apply                       # make every declared link that is missing on this machine
```

STATUS is `ok`, `pending` (the wsm space is not installed), `unlinked` (a folder no entry
names), `missing`, `conflict` (something else is at the link's path), `unknown` (no such wsm
space), `no folder`, `dangling` (the folder is gone, ovm's link is not), `no vault` (an entry
naming a vault not in the vaults home) or `orphan` (a link ovm made that no entry declares any more).

wsm tells ovm when a space is installed or removed: this package's `install.sh` registers
`ovm space apply --callback` as a wsm listener (`anfs callback list wsm` lists it under
`anfs/obsidian`), which wsm runs as `ovm space apply --callback space.installed <id>...` or
`--callback space.removed <id>...`. wsm knows nothing about ovm or vaults.

### Tasks

`ovm tasks` lists the open tasks (`- [ ]`, `* [ ]`, `+ [ ]`, `1. [ ]`, `1) [ ]`, nested, in a
callout) of every `.md` file the walk meets (the same walk as `docs`: hidden folders,
`node_modules` and `exclude:` skipped; `index.md` and `log.md` are read). Done tasks (`[x]`) and
any other box (`[-]`, `[/]`) are not listed. The scope is `docs`': the vault you are in, every
vault, `<vault>`, `<vault>/<space>` (or `<space>` in the vault you are in), a DIR, or `--to
<wsm space>` (every vault space `links.yml` links into it, across vaults; the wsm space need not
be installed). Which of its tasks: the list flags (`--space='apex/anfs*'`, `--file='spaces/x/*'`,
`--tags=go`).

`--json` is what `user/pjm` pulls (`ovm tasks --json`, with the scope its config names), with
exactly these keys, sorted by vault, file and line:

| Key | Value |
| --- | --- |
| `vault_id`, `vault` | the vault's id and its entry in the vaults home |
| `file`, `line` | the path from the vault's root, and the line (a string) |
| `doc` | the file's frontmatter `id`, or null (always null for `index.md` and `log.md`) |
| `space` | the vault space, `<vault>/<space>`, or null |
| `section` | the nearest heading above (closing `#`s stripped), or null |
| `parent` | the text of the enclosing task (open or done), or null |
| `tags` | the text's `#tags`, without `#`, once each, not inside inline code: a list |
| `text` | the line after the box, trimmed, tags left in |

A key added here is a change to pjm's contract: agree it with pjm first. Fenced code (```` ``` ````
and `~~~`) and the frontmatter are skipped; indented code blocks, `%% %%` and HTML comments and
setext headings are not understood. A task reached by two sources (two `--to` whose links
overlap) is pulled twice.

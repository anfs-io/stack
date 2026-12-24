# anfs/bosun

bosun, a coding agent on Claude in Ruby, as a harness package (anfs-z4jh4): agm can start it in
a space's session and, where the space chooses it, it holds the space's coordinator.

## The package

- **Install.** `ppm install anfs/bosun` brings Homebrew's Ruby (`brew: [ruby]`) and installs the
  app's gems in a bundle of its own, `~/.local/share/bosun/bundle` (`install.sh` runs
  `bosun __install`); `ppm remove anfs/bosun` takes the bundle away (`bosun __uninstall`). Its
  settings (`~/.config/bosun/bosun.local.env`) and sessions (`~/.local/state/bosun`) stay.
- **The key.** ANTHROPIC_API_KEY from the environment, never a file: anfs/fnox wraps `bosun`
  with it (`meta.fnox.wrap`). Or `ant auth login`, whose profile the client reads itself.
- **The launcher**, `~/.local/bin/bosun`, runs the app on Homebrew's Ruby (BOSUN_RUBY to choose
  another) with the bundle, frozen to `Gemfile.lock`, without its test and development groups.
- **The harness.** `meta.harness` says where it reads what `agm apply` gives it (instructions
  `~/.config/bosun/AGENTS.md` and the project's `AGENTS.md`; skills from `~/.agents/skills` and
  `.agents/skills`), that it runs agm's `start` and `before-edit` hooks itself, and that it meets
  the `coordinate` contract at priority 10 (anfs/claude's is 20). agm's adapter,
  `~/.local/lib/agm.d/bosun/adapter`, has nothing to write: its hooks are always in place.
- **Choosing it as a space's coordinator.** `agm: {coordinator: {harness: bosun}}` in a space's
  space.yml (or a parent's: the cascade, `agm help coordinator`), or AGM_COORDINATOR_HARNESS=bosun
  for the machine; `wsm install` records it. `agm session show <space>` says which harness and
  from where. Then `agm session create bosun --dir <the space's root>` starts it headless: it takes
  the coordinator and waits for the space's events.

## Tests

`tests/app.bats` runs the Minitest suite and RuboCop and checks the launcher and the adapter;
`tests/coordinator.bats` is the e2e: a temp-HOME organisation whose root space chooses bosun, a
subspace with a repository, core's real agm and wsm, a session host that runs each session as a
process (its stdin what `agm session send` delivers), and the fake Messages API's scripted
replies. It proves the cascade, the take (`agm session ls`: HARNESS bosun, COORDINATOR yes), the
wake by a note, a read, a command, an edit the guard refuses, the answer by `agm message send`,
release and stop. No real Anthropic call: the fake by ANTHROPIC_BASE_URL, every other HTTPS to a
dead proxy; podman, brew, ssh, launchctl, herdr and curl are fakes that fail a test if reached.

    BOSUN_TEST_BUNDLE=<a BUNDLE_PATH with the test group> timeout 900 bats packages/bosun/tests </dev/null

The core checkout is ANFS_TEST_LIB's (`<core>/distro/lib/anfs`), else the one beside this
source; with no bundle that has the test gems, the tests skip.

## The app (Ruby)

`~/.local/lib/bosun` (this package's `home/.local/lib/bosun`) is bosun itself: a coding agent in
plain Ruby on the official `anthropic` gem, grown from the DIY harness spike
(`cnfs/partitia/spikes/harness/diy`). It runs at a terminal (the REPL) or headless, where agm can
run it as a space's coordinator.

### What it is

- **The loop.** An agent is a loop: send the conversation to the model; when the reply asks for
  tools, run them and send the results back; stop when the reply is plain text.
  `lib/bosun/agent.rb` is that inner loop; `repl.rb` and `headless.rb` are the outer loops that
  feed it input. Replies stream as they are written.
- **Tools.** `read_file`, `write_file`, `edit_file`, `list_files`, `delete_file` and `bash`
  (`coding.rb`), the skill tools, `run_phase`, and `--toolset tasks` (a to-do list in the
  workspace's `tasks.json`). File paths resolve against the workspace root and cannot leave it;
  `bash` starts in the root and is not sandboxed. Headless adds `ask` (below).
- **Guardrails.** Each turn has a step limit and a token limit (`BOSUN_MAX_STEPS`,
  `BOSUN_MAX_TOKENS`), with every pending tool call answered when it stops. Long tool results are
  cut to their head and tail (`BOSUN_MAX_RESULT`). At a terminal, every destructive call asks first
  (`y`, `N`, or `a` for the rest of the session; for `bash`, `a` covers only that exact command);
  `--yolo` skips the asking.
- **agm's guard.** Before `write_file`, `edit_file`, `delete_file` or `create_skill` touches a
  file, and before the permission prompt, bosun runs `agm hook run before-edit --json -- <real path>`
  (`guard.rb`). A `deny` refuses the call, and the model is told not to retry it as-is; a `note`
  lets it run with agm's text after the result. No agm, a crash, or any other answer lets it run
  (it fails open, as anfs/claude's hook does). Bash commands are not inspected.
- **Context.** Cache breakpoints on the tools, the system prompt and the newest block. Past
  `BOSUN_COMPACT_AT` tokens the conversation is compacted on demand (the `compact-2026-09-04`
  beta): the server's summary block replaces the older history, a new prompt is kept word for
  word, and `/compact` does it at once.
- **Phases.** For long tasks the lead hands a self-contained goal to `run_phase`: a fresh
  subagent with its own context and step limit (`BOSUN_PHASE_MAX_STEPS`); only its report comes
  back, and its tokens count toward the turn.
- **Skills.** Folders of instructions loaded only when a task matches, in the shared skill folders
  every harness reads: the project's `<root>/.agents/skills/<name>/SKILL.md` and the person's
  `~/.agents/skills/<name>/SKILL.md` (the project's wins a name clash), in Claude Code's format.
  The system prompt lists each skill's name and description; `load_skill` returns the
  instructions and the absolute paths of the skill's other files; `create_skill` writes the
  project's.
- **Instructions and the space.** The system prompt, rebuilt each turn, adds the person's
  instructions (`~/.config/bosun/AGENTS.md`, where agm apply links them) and the project's
  (`<root>/AGENTS.md`). At start bosun runs `wsm exec` and `agm hook run start --json --dir <root>`
  in the root; what they say goes in as the space's context.
- **Sessions.** The conversation is saved after every turn; `/resume` lists and reopens saved
  sessions. Other commands at the terminal: `/usage` (tokens, with an estimated cost), `/clear`,
  `/settings`, `/skills`, `/help`, and `! cmd` (run a command; the model sees it with the next
  message).
- **Its environment.** Every command its tools run carries `AGM_AGENT=bosun`, `DSM_AGENT=bosun`,
  `BOSUN=1` and `BOSUN_SESSION_ID` (a UUID for the run): agm refuses a guard skip from an agent,
  and events name the actor bosun.

### Headless

`bosun --headless`, or any run whose stdin is not a terminal. Flags: `--root DIR`, `--model M`
(the run's `BOSUN_MODEL`; agm session create passes it), `--toolset tasks`, `--yolo`.

- It never prompts: every tool runs without asking (it says so once on stderr), file edits still
  pass agm's guard, and slash commands and `!` lines are text for the model.
- An input is what arrives on stdin until `BOSUN_INPUT_QUIET` seconds (0.3) pass with nothing more,
  so a message delivered as several lines is one input. Each input is one turn; the reply goes to
  stdout (the session's log) and the session is saved after every turn. An API error is printed
  and the turn dropped; the run goes on.
- The system prompt tells the model no person reads the terminal: messages arrive as input
  (`[agm message from <sender>...]`); it replies to a peer with `agm session send` and notes a
  coordinator with `agm message send`. A question for the person goes through the `ask` tool
  (`ask.rb`, the one way to ask): `agm message send --to <space> <question>` to the space above or
  the one that asked, returning at once; the answer comes later as a message.
- **The coordinator.** At a space's root (`space.yml`) whose coordinator's harness is bosun
  (`agm --json session show`'s `harness`), bosun takes the lease (`agm session claim --kind bosun
  --pid <pid>`; another holder: it says so and doesn't listen) and listens with `agm __listen
  --claim <id>`. Each batch of the space's events is a turn, prefixed with a line saying what it
  is; while a turn runs it doesn't listen (agm keeps the cursor, so events meanwhile come as the
  next batch). The prompt says it is the space's coordinator and that its instructions are agm's
  (`agm help coordinator`). It serves past the end of stdin until the lease is lost or a signal.
- **The end.** At EOF (not the coordinator), a lost lease, or TERM, INT or HUP: a running turn is
  closed and saved, the listener is stopped, `agm session release --claim <id> --reason
  session-end` runs, and bosun exits 0.

`agm` and `wsm` are found on PATH; `BOSUN_AGM` and `BOSUN_WSM` name others.

### Settings

`~/.config/bosun/bosun.env` (shipped: every setting, commented out at its default) and
`~/.config/bosun/bosun.local.env` beside it (this machine's values). Both are `NAME=value` lines,
read and never sourced; a value may be quoted and a leading `~/` is the home folder. The
environment wins over both files, `bosun.local.env` over `bosun.env`, and `--model` over all.
`/settings` shows each value and its source (`bosun.env`, `bosun.local.env`, `environment`,
`command line`, `default`, `session`) and changes one for the session.

| Setting | What it does | Default |
|---|---|---|
| `BOSUN_MODEL` | The model | `claude-haiku-5-5` |
| `BOSUN_MAX_STEPS` | Model calls per turn | `25` |
| `BOSUN_PHASE_MAX_STEPS` | Model calls per phase | `12` |
| `BOSUN_MAX_TOKENS` | Tokens per turn, phases included | `300000` |
| `BOSUN_COMPACT_AT` | Context size (tokens) that triggers compaction | `90000` |
| `BOSUN_MAX_RESULT` | Longest tool result (characters) | `20000` |
| `BOSUN_MAX_OUTPUT` | Longest reply (tokens) | `32000` |
| `BOSUN_LOG` | Log every request and response (`on`/`off`) | `off` |
| `ANTHROPIC_BASE_URL` | The API's endpoint | the client's |

The API key is never a setting: the client takes `ANTHROPIC_API_KEY` (or `ANTHROPIC_AUTH_TOKEN`,
or an `ant auth login` profile) from the environment. A key in either file is ignored with a
warning; with no credential at all bosun stops with one line saying so.

### Where state goes

Nothing is written in the workspace but what the tools write. Each workspace's state is under
`${XDG_STATE_HOME:-~/.local/state}/bosun`, keyed by a filename-safe slug of its root
(`/Users/me/proj` is `Users-me-proj`): `sessions/<key>/<YYYYmmdd-HHMMSS>.json`, the request logs
`logs/<key>/<session>.jsonl` (with `BOSUN_LOG` on), and the input history `history/<key>`.

### Running the tests

```sh
cd packages/bosun/home/.local/lib/bosun        # in a source checkout
export BUNDLE_PATH=~/.cache/bosun-dev/bundle   # a bundle of your own, with the test and
bundle install                                 # development groups (BOSUN_TEST_BUNDLE for bats)
bundle exec rake test     # Minitest: test/**/*_test.rb
bundle exec rubocop
```

No test calls the Anthropic API or needs a key: the agent loop runs against `FakeClient`
(`test/support/fake_client.rb`), or the real `anthropic` gem against `FakeAPI`
(`test/support/fake_api.rb`), a WEBrick server on 127.0.0.1 that answers `POST /v1/messages`
(streamed as server-sent events, or JSON) and `/v1/messages/count_tokens` from scripted replies.
agm and wsm are stubs. Every test gets its own workspace, HOME and XDG folders. For bats,
`FakeAPI` runs as a script:

```sh
ruby test/support/fake_api.rb --script replies.json --port-file port [--log requests.jsonl]
```

`replies.json` is a JSON array of `{"content": [blocks], "stop_reason": ..., "usage": {...}}`; it
writes the port once it listens and logs each request as a JSON line (never the key). It needs
the bundle's test group (webrick).

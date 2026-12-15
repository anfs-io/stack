# nvim

Neovim, with ripgrep and the tree-sitter CLI, and a plugin config managed by lazy.nvim. Plugins
and language parsers install when the package does.

The **leader** key is `,`: `,f` means press `,` then `f`.

## Opening files

- **Find a file by name:** `,f` opens a search box (Telescope). Type part of the name, move with
  the arrow keys or `<C-n>`/`<C-p>`, and `<CR>` opens it (`<C-v>` in a vertical split, `<C-x>` a
  horizontal one). `<Esc>` closes it.
- **Search inside files:** `,fg` greps the whole project the same way.
- **Recent files:** `,,`. **Open buffers:** `,bb`, or `,bf` in a floating tree.
- **Back to the previous buffer:** `gF`.

## The file tree (neo-tree)

`<C-n>` opens the tree on the left, with the current file selected. Inside it:

| Key | |
| --- | --- |
| `<CR>` | open the file, or open/close the folder |
| `a` | add a file (end the name with `/` for a folder) |
| `r` / `d` / `m` / `c` | rename / delete / move / copy |
| `J` / `K` | jump to the last / first item in this folder |
| `H` | show or hide gitignored files (shown dimmed at first) |
| `<BS>` / `.` | go up a folder / make this folder the root |
| `?` | every key |
| `q` | close the tree |

## Editing a directory as text (oil)

`-` opens the current file's folder in a floating window, where each line is a file. Rename by
editing a line, delete by deleting it, create by adding one, then `:w` to apply the changes. `-`
goes up a folder, `<CR>` opens what's under the cursor, `<C-c>` closes it and `g?` shows the keys.

## Saving and quitting

`,w` save · `,wq` save and quit · `,wqa` save all and quit · `,qa` quit without saving

## Writing code

- **Completion** pops up as you type: `<Tab>` / `<S-Tab>` move through it, `<CR>` accepts,
  `<C-Space>` opens it on demand. In a snippet, `<Tab>` jumps to the next field.
- **Language servers** (via Mason) give these, in any language that has one installed:

  | Key | |
  | --- | --- |
  | `K` | docs for the word under the cursor |
  | `,gd` / `,gr` | go to the definition / list the references |
  | `,rn` | rename everywhere |
  | `,ca` | code actions (quick fixes) |
  | `,gf` | format the file |
  | `gl` | show this line's error or warning |
  | `gw` / `gW` | jump to the next / previous one |

- **Highlighting** comes from tree-sitter, for every language with a parser installed.

## AI help (avante)

Avante talks to Claude. It reads your key from `AVANTE_ANTHROPIC_API_KEY` (else
`ANTHROPIC_API_KEY`). With stack/fnox, `nvim` gets it from 1Password when it starts and your
shell never holds it (secrets: declared in `package.yml`, `meta.fnox.wrap`). Put the value in
your values file, `~/.config/fnox/secrets.toml` (`vsm secret add AVANTE_ANTHROPIC_API_KEY --item
<item>`; stack/fnox's README). nvim started
by another program (`$EDITOR` from git) gets no key.

Avante's native libraries are compiled with cargo when the plugin is installed or updated (a
minute or two). If `,aa` says "Make sure to build avante", run `:Lazy build avante.nvim` and
restart nvim.

- `,aa` opens the chat sidebar about the current file. Type a question and press `<CR>` (or
  `<C-s>` while typing). `,at` shows or hides the sidebar.
- `,ae` with lines selected asks Claude to change just those lines.
- When it suggests a change, `a` applies the one under the cursor and `A` applies them all. A
  change that conflicts shows both versions: `co` keeps yours, `ct` takes Claude's, `]x` / `[x`
  move between conflicts.
- **Model:** `claude-sonnet-5-5` unless you choose another: put
  `NVIM_AVANTE_MODEL=claude-opus-5-5` (for example) in `~/.config/nvim/nvim.local.env`, or set it
  in the environment. `nvim.env` beside it lists the settings.

## Windows and tmux

`<C-h>` `<C-j>` `<C-k>` `<C-l>` move between split windows (and on into tmux panes, with the tmux
package). `,ty` copies the last yank to tmux's buffer; `,tp` pastes tmux's buffer.

## More

- Other packages add to this config: language packages (ruby, go, ...) their language server,
  parsers and keys; git the git keys (see its README); obsidian the notes plugin.
- `:Lazy` manages plugins, `:Mason` language servers, `:TSUpdate` updates parsers.
- `.base` files open as YAML.

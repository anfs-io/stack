# nvim — Neovim and its plugin config

Neovim with a lazy.nvim plugin config. `home/` is linked into `$HOME` file by file, so a new file
here needs the package installed again (`ppm install -f nvim`) before nvim sees it.

## Layout

```
package.yml                      brew deps (neovim, ripgrep, tree-sitter-cli), depends: rust (avante's build), meta.fnox.wrap (avante's key); bump version: on change
install.sh                       post_install: Lazy! sync, then TSInstallWait (parsers built)
README.md                        for the person using the editor (see "The README")
home/.config/nvim/
  init.lua                       bootstraps lazy, loads options and lua/filetypes/*.lua
  nvim.env                       every setting the config reads, #NAME=default (anfs convention)
  lua/env.lua                    env.get(NAME, default): environment > nvim.local.env > nvim.env
  lua/options.lua                editor options and the global keys
  lua/plugins/*.lua              one lazy spec per file, loaded automatically
  lua/plugins/lsp/*.lua          { server = opts } tables, merged and enabled by plugins/lsp.lua
  lua/plugins/treesitter/*.lua   { ensure_installed = {...} }, merged by plugins/treesitter.lua
```

avante's key reaches nvim through stack/fnox (ADR anfs-001): `package.yml` declares
`meta.fnox.wrap: {nvim: [AVANTE_ANTHROPIC_API_KEY]}`, and the `nvim` function stack/fnox makes from
it resolves the key from the user's fnox files for that process only. Never read a key from a file
or put one in `nvim.env`; a new variable the config reads goes into that list (and the version is
bumped).

**Other packages extend this config** by linking their own files into those same directories:
ruby, go, rust, elixir, ... add `plugins/lsp/<lang>.lua` and `plugins/treesitter/<lang>.lua`; git
adds `plugins/git.lua` (gitsigns, fugitive); rails `plugins/rails.lua`; tmux
`plugins/vim-tmux-navigator.lua`; obsidian its plugin. Change a language's server or parsers in that language's package, not here. `ls -l
~/.config/nvim/lua/plugins/` shows which package each file comes from.

## Editing

- A lazy spec with its own `config` function must call `setup(opts)` itself (`config = function(_,
  opts) require("x").setup(opts) ... end`), or its `opts` are ignored.
- Per-person values (avante's model) are settings: add a `#NAME=default` line to `nvim.env`
  (prefixed `NVIM_`) and read it with `require("env").get(NAME, default)`. Never hard-code what
  people choose differently.
- Keep the config current: no comments about old versions or deprecations, no compatibility code.
  History goes in the commit message.
- A tool the config needs goes in `package.yml`'s `brew:`; never install it by hand.

## Upstream

These plugins change quickly. When you touch a plugin's spec, read its upstream README (and
changelog, if it has one) for the current setup and options, and bring the spec in line. Pinned
versions (`version =`, `tag =`, `branch =`) are deliberate: check whether a newer one exists and
say so, rather than moving it silently.

## Checking a change

Start nvim headless and print what it reported; nothing should come back:

```sh
nvim --headless "+lua vim.defer_fn(function() print(vim.fn.execute('messages')) vim.cmd('qa!') end, 3000)"
```

Then open a file of the kind you changed, and run `:checkhealth <plugin>` where the plugin has one.

## The README

For someone who rarely uses nvim: a walkthrough by task (opening files, the tree, editing code,
AI), each with the keys that do it, as they are in the config. Only this package's keys; other
packages' keys go in their own READMEs. Update it in the same change as a key.

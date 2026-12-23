# nvim — Neovim, lazy.nvim and the drop-in folders

A framework package (anfs-k0ski): Neovim, lazy.nvim and the folders other packages fill, with no
opinions. A person's options, keys, theme and plugin choices are their own package's (the example:
rjayroach/nvim, in rjayroach's source), written only into these folders; never add one here. `home/` is linked into `$HOME` file by file, so a new file
here needs the package installed again (`ppm install -f nvim`) before nvim sees it.

## Layout

```
package.yml                      brew deps (neovim, ripgrep, tree-sitter-cli); bump version: on change
install.sh                       post_install: Lazy! sync, then TSInstallWait (parsers built)
README.md                        the folders, for a person or a package filling them
home/.config/nvim/
  init.lua                       bootstraps lazy; requires lua/config/*.lua, lazy's plugins, lua/filetypes/*.lua
  nvim.env                       every setting the config reads, #NAME=default (anfs convention): none of its own
  lua/env.lua                    env.get(NAME, default): environment > nvim.local.env > nvim.env
  lua/config/*.lua               (other packages') options and keys, before the plugins
  lua/plugins/*.lua              one lazy spec per file, loaded automatically
  lua/plugins/lsp/*.lua          { server = opts } tables, merged and enabled by plugins/lsp.lua
  lua/plugins/treesitter/*.lua   { ensure_installed = {...} }, merged by plugins/treesitter.lua
```

A key a plugin reads (avante's) is declared by the package that ships the plugin
(`meta.fnox.wrap` in its package.yml: rjayroach/nvim's), never here.

**Other packages extend this config** by linking their own files into those same directories:
ruby, go, rust, elixir, ... add `plugins/lsp/<lang>.lua` and `plugins/treesitter/<lang>.lua`;
rails `plugins/rails.lua`; obsidian its plugin; a person's package (rjayroach/nvim, rjayroach/git,
rjayroach/tmux) its options in `config/20-<organisation>.lua` and its plugins. Change a language's server or parsers in that language's package, not here. `ls -l
~/.config/nvim/lua/plugins/` shows which package each file comes from.

## Editing

- A lazy spec with its own `config` function must call `setup(opts)` itself (`config = function(_,
  opts) require("x").setup(opts) ... end`), or its `opts` are ignored.
- No opinions here: an option, a key, a theme or a plugin a person chooses is their package's. A
  package's per-machine values are settings it reads with `require("env").get(NAME, default)`
  (prefixed `NVIM_`) and lists in its README.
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

The folders and the two extension points (lsp, treesitter), for a person or a package filling
them. The walkthrough of keys is the content package's README (rjayroach/nvim's).

# nvim

Neovim, its plugin manager ([lazy.nvim](https://github.com/folke/lazy.nvim)), ripgrep and the
tree-sitter CLI, and nothing else: with this package alone nvim behaves as it ships (no plugins
but those below, no keys, no theme). A framework package (anfs-k0ski): it sets where
configuration goes, and your options, keys, theme and plugins come from a package of your own (or
the example one, `rjayroach/nvim`).

## Where your settings go

`~/.config/nvim/init.lua` is this package's. It requires, in this order:

| Folder | What goes in it |
| --- | --- |
| `lua/config/*.lua` | your options, keys and the leader, in name order, before any plugin (a package's own file is `lua/config/20-<organisation>.lua`) |
| `lua/plugins/*.lua` | one lazy spec per file; lazy.nvim imports the folder |
| `lua/filetypes/*.lua` | per-filetype settings, in name order, after the plugins |

Two specs here are for the packages that add a language (anfs/ruby, anfs/go, anfs/rust, ...):
`lua/plugins/lsp.lua` (Mason and nvim-lspconfig) enables every server a
`lua/plugins/lsp/<name>.lua` declares (`return { server = opts }`), and `lua/plugins/treesitter.lua`
builds every parser a `lua/plugins/treesitter/<name>.lua` names (`return { ensure_installed = {...}
}`) and highlights with them. When a completion plugin's `cmp_nvim_lsp` is there, the servers get
its capabilities.

A package that adds plugins syncs them from its own `post_install` (`nvim --headless "+Lazy! sync"
"+TSInstallWait" +qa`, as this package's does). Removing it removes its files, and nvim is stock
again the next time it starts; lazy's clones stay in `~/.local/share/nvim/lazy` (`:Lazy clean`
removes the ones no spec names).

## Settings

`~/.config/nvim/nvim.env` lists the settings this config reads (none of its own); a package's
`lua/` files read theirs with `require("env").get(NAME, default)` (environment, then
`nvim.local.env`, then `nvim.env`), and its README lists them.

## More

`:Lazy` manages plugins, `:Mason` language servers, `:TSUpdate` updates parsers.

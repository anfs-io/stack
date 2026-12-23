-- init.lua — anfs/nvim: Neovim, its plugin manager (lazy.nvim) and the folders other packages and
-- you fill, and nothing else: stock Neovim (anfs-k0ski).
--
--   lua/config/*.lua      your settings (options, keys, the leader), required in name order before
--                         the plugins: a package's own file is lua/config/20-<organisation>.lua
--   lua/plugins/*.lua     one lazy spec per file (lazy.nvim imports the folder); lsp.lua and
--                         treesitter.lua here read lua/plugins/lsp/*.lua and treesitter/*.lua
--   lua/filetypes/*.lua   per-filetype settings, required in name order after the plugins

-- Every Lua file (or link to one) in lua/<dir>/, required in name order
local function require_dir(dir)
  local handle = vim.uv.fs_scandir(vim.fn.stdpath("config") .. "/lua/" .. dir)
  if not handle then return end
  local modules = {}
  while true do
    local name, type = vim.uv.fs_scandir_next(handle)
    if not name then break end
    if (type == "file" or type == "link") and name:match("%.lua$") then
      table.insert(modules, name:sub(1, -5))
    end
  end
  table.sort(modules)
  for _, module_name in ipairs(modules) do
    require(dir .. "." .. module_name)
  end
end

-- Clone the Lazy package manager if it doesn't exist locally; should be found in ~/.local/share/nvim/lazy
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not vim.uv.fs_stat(lazypath) then
  vim.fn.system({
    "git",
    "clone",
    "--filter=blob:none",
    "https://github.com/folke/lazy.nvim.git",
    "--branch=stable", -- latest stable release
    lazypath,
  })
end
vim.opt.rtp:prepend(lazypath)

require_dir("config")
require("lazy").setup("plugins")
require_dir("filetypes")

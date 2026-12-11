
-- Clone the Lazy package manager if it doesn't exist locally; should be found in ~/.local/share/nvim/lazy
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not (vim.uv or vim.loop).fs_stat(lazypath) then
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

require("options")
require("lazy").setup("plugins")

-- Require every Lua file/symlink in the lua/filetypes/ directory, in name order
local filetypes_dir = vim.fn.stdpath("config") .. "/lua/filetypes"
local handle = vim.loop.fs_scandir(filetypes_dir)

if handle then
  local modules = {}
  while true do
    local name, type = vim.loop.fs_scandir_next(handle)
    if not name then break end

    -- Accept BOTH regular files and symlinks that end in .lua
    if (type == "file" or type == "link") and name:match("%.lua$") then
      table.insert(modules, name:sub(1, -5)) -- strip ".lua"
    end
  end
  table.sort(modules)
  for _, module_name in ipairs(modules) do
    require("filetypes." .. module_name)
  end
end

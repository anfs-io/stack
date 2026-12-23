-- treesitter.lua — anfs/nvim: nvim-treesitter (https://github.com/nvim-treesitter/nvim-treesitter),
-- for the packages that add a language: each ships lua/plugins/treesitter/<name>.lua,
-- { ensure_installed = {...} }, and every parser named there is built. Highlighting by
-- tree-sitter wherever a parser exists. Which parsers are yours or a language package's.

-- Load treesitter-specific configurations from other packages
local function load_treesitter_configs()
  local configs = {}
  local config_dir = vim.fn.stdpath("config") .. "/lua/plugins/treesitter"

  -- Check if the treesitter config directory exists
  if vim.fn.isdirectory(config_dir) == 1 then
    -- Load all lua files from the treesitter config directory
    for _, file in ipairs(vim.fn.readdir(config_dir)) do
      if file:match("%.lua$") then
        local module_name = file:gsub("%.lua$", "")
        local ok, config = pcall(require, "plugins.treesitter." .. module_name)
        if ok and type(config) == "table" then
          table.insert(configs, config)
        end
      end
    end
  end

  return configs
end

-- Merge ensure_installed parsers from all configs
local function merge_ensure_installed(configs)
  local parsers = {}
  local seen = {}

  for _, config in ipairs(configs) do
    if config.ensure_installed then
      for _, parser in ipairs(config.ensure_installed) do
        if not seen[parser] then
          seen[parser] = true
          table.insert(parsers, parser)
        end
      end
    end
  end

  -- Sort for consistent ordering
  table.sort(parsers)
  return parsers
end

-- Load all configs
local treesitter_configs = load_treesitter_configs()

return {
  "nvim-treesitter/nvim-treesitter",
  branch = "main",
  lazy = false,
  build = ":TSUpdate",
  config = function()
    -- Builds missing parsers in the background and returns a task.
    local install = require("nvim-treesitter").install(merge_ensure_installed(treesitter_configs))

    -- For install.sh: wait for that install to finish before a headless run quits.
    vim.api.nvim_create_user_command("TSInstallWait", function()
      install:wait(600000) -- ms
    end, { desc = "Wait for the configured parsers to finish installing" })

    -- Highlight with treesitter wherever a parser exists (pcall skips filetypes without one).
    vim.api.nvim_create_autocmd("FileType", {
      group = vim.api.nvim_create_augroup("treesitter-highlight", { clear = true }),
      callback = function(args)
        pcall(vim.treesitter.start, args.buf)
      end,
    })
  end,
}

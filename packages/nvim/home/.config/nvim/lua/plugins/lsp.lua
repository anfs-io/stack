-- lsp.lua — anfs/nvim: language servers, for the packages that add a language (anfs/ruby, anfs/go,
-- ...): each ships lua/plugins/lsp/<lang>.lua, a table of server = opts, and Mason installs and
-- enables every one. No keys: those are yours (lua/config/), or a package's of yours.

-- Every server the files in lua/plugins/lsp/ declare (each returns a table of server = opts),
-- merged into one table: a later file's server replaces an earlier one's
local function lsp_servers()
  local servers = {}
  local lsp_dir = vim.fn.stdpath('config') .. '/lua/plugins/lsp'
  for _, file in ipairs(vim.fn.globpath(lsp_dir, '*.lua', false, true)) do
    local name = vim.fn.fnamemodify(file, ':t:r')
    local ok, config = pcall(require, 'plugins.lsp.' .. name)
    if ok and type(config) == 'table' then
      servers = vim.tbl_extend('force', servers, config)
    end
  end
  return servers
end

return {
  {
    'williamboman/mason.nvim',
    version = "v2.0.1",
    config = function()
      require('mason').setup()
    end,
  },
  {
    'williamboman/mason-lspconfig.nvim',
    version = "v2.1.0",
    dependencies = { 'williamboman/mason.nvim' },
    config = function()
      local servers = lsp_servers()

      require('mason-lspconfig').setup({
        ensure_installed = vim.tbl_keys(servers),
        automatic_installation = true,
        automatic_enable = false,
      })
    end,
  },
  {
    'neovim/nvim-lspconfig',
    dependencies = {
      'williamboman/mason-lspconfig.nvim',
    },
    lazy = false,
    config = function()
      -- A completion plugin's capabilities, when one is installed (cmp-nvim-lsp), else the stock ones
      local ok, cmp_lsp = pcall(require, 'cmp_nvim_lsp')
      local capabilities = ok and cmp_lsp.default_capabilities() or nil

      local servers = lsp_servers()

      for server, opts in pairs(servers) do
        opts.capabilities = opts.capabilities or capabilities
        vim.lsp.config[server] = opts
      end

      vim.lsp.enable(vim.tbl_keys(servers))
    end,
  },
}

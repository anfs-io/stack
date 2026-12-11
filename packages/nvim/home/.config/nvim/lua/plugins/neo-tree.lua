-- https://github.com/cpow/neovim-for-newbs
return {
  "nvim-neo-tree/neo-tree.nvim",
  branch = "v3.x",
  dependencies = {
    "nvim-lua/plenary.nvim",
    "nvim-tree/nvim-web-devicons",
    "MunifTanjim/nui.nvim",
  },
  config = function(_, opts)
    require("neo-tree").setup(opts)
    vim.keymap.set("n", "<C-n>", ":Neotree filesystem reveal left<CR>", {})
    vim.keymap.set("n", "<leader>bf", ":Neotree buffers reveal float<CR>", {})
  end,
  opts = {
    filesystem = {
      filtered_items = {
        visible = true, -- don't hide filtered items on open
        hide_gitignored = true,
        hide_dotfiles = false,
        hide_by_name = {
          ".github",
          ".gitignore",
          "package-lock.json",
          ".changeset",
          ".prettierrc.json",
        },
        never_show = { ".git" },
      },
    },
    window = {
      mappings = {
        -- J / K: jump to the last / first item in the current folder
        ["J"] = function(state)
          local node = state.tree:get_node()
          local siblings = state.tree:get_nodes(node:get_parent_id())
          require("neo-tree.ui.renderer").focus_node(state, siblings[#siblings]:get_id())
        end,
        ["K"] = function(state)
          local node = state.tree:get_node()
          local siblings = state.tree:get_nodes(node:get_parent_id())
          require("neo-tree.ui.renderer").focus_node(state, siblings[1]:get_id())
        end,
      },
    },
  },
}

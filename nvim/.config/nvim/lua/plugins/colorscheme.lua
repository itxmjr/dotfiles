-- Colorscheme: catppuccin-mocha (dark, non-blue) with transparency
return {
  -- Configure catppuccin with transparent background
  {
    "catppuccin/nvim",
    name = "catppuccin",
    priority = 1000,
    lazy = false,
    opts = {
      flavour = "mocha", -- darkest variant
      transparent_background = true, -- makes bg transparent so terminal shows through
      dim_inactive = {
        enabled = false,
      },
      integrations = {
        gitsigns = true,
        treesitter = true,
        notify = true,
        mini = { enabled = true },
        noice = true,
        which_key = true,
        flash = true,
        mason = true,
        snacks = true,
        native_lsp = {
          enabled = true,
        },
      },
    },
    config = function(_, opts)
      require("catppuccin").setup(opts)
      vim.cmd.colorscheme("catppuccin")
    end,
  },

  -- Tell LazyVim to use catppuccin
  {
    "LazyVim/LazyVim",
    opts = {
      colorscheme = "catppuccin",
    },
  },
}

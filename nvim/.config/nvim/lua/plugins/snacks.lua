-- Snacks.nvim — manually managed to work around clone issues
-- This tells lazy.nvim to use the locally-cloned copy instead of trying to clone
return {
  {
    "folke/snacks.nvim",
    dir = vim.fn.stdpath("data") .. "/lazy/snacks.nvim",
    priority = 1000,
    lazy = false,
  },
}

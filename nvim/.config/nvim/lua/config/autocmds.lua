-- Autocmds are automatically loaded on the VeryLazy event
-- Default autocmds that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/autocmds.lua

local function make_transparent()
  local groups = {
    "Normal",
    "NormalNC",
    "NormalFloat",
    "FloatBorder",
    "SignColumn",
    "LineNr",
    "CursorLineNr",
    "FoldColumn",
    "EndOfBuffer",
    "MsgArea",
    "SnacksNormal",
    "SnacksDashboardNormal",
  }
  for _, group in ipairs(groups) do
    vim.api.nvim_set_hl(0, group, { bg = "none", ctermbg = "none" })
  end
end

-- Run immediately on load
make_transparent()

-- Also re-apply on colorscheme change or new window creation
vim.api.nvim_create_autocmd({ "ColorScheme", "UIEnter", "BufEnter" }, {
  group = vim.api.nvim_create_augroup("TransparentBackground", { clear = true }),
  callback = make_transparent,
})

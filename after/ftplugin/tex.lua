vim.notify("after/ftplugin/tex.lua", vim.log.levels.INFO)

require("custom.zotero").attach(vim.api.nvim_get_current_buf())

-- Vim's own spell checker (z= to fix, ]s/[s to jump); underlines stay off so
-- ltex-ls-plus diagnostics are the single source of feedback.
vim.opt_local.spelllang = "en_gb"
vim.keymap.set("n", "<leader>ls", "<cmd>setlocal spell!<cr>", { buffer = true, desc = "Toggle spell underlines" })

require("custom.proofread").attach(vim.api.nvim_get_current_buf())

require("custom.latex").attach(vim.api.nvim_get_current_buf())

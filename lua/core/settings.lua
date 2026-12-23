vim.notify("lua/core/settings.lua")

vim.g.completion = true
vim.g.colorscheme = "gruvbox"
vim.g.mapleader = " "
vim.g.maplocalleader = "\\"
vim.g.have_nerd_font = true
vim.opt.relativenumber = true
vim.opt.number = true
vim.opt.breakindent = true
vim.opt.hidden = true
vim.opt.laststatus = 2
vim.opt.backupskip = "/tmp/*,/var/*,/private/tmp/*"
vim.opt.ignorecase = true
vim.opt.smartcase = true
vim.opt.signcolumn = "yes:3"
vim.opt.updatetime = 500
vim.opt.timeoutlen = 500
vim.opt.splitright = true
vim.opt.splitbelow = true
vim.o.termguicolors = true
vim.opt.tabstop = 2
vim.opt.softtabstop = 2
vim.opt.shiftwidth = 2
vim.opt.expandtab = true
vim.opt.smartindent = true
vim.opt.autoindent = true
vim.opt.colorcolumn = "80"
vim.opt.list = true
vim.opt.listchars = { tab = "» ", trail = "·", nbsp = "␣" }
vim.opt.inccommand = "split"
vim.opt.cursorline = true
vim.opt.scrolloff = 10
vim.opt.sidescrolloff = 10

vim.g.loaded_python3_provider = 0
vim.g.loaded_ruby_provider = 0
vim.g.loaded_perl_provider = 0

-- A .tex file without LaTeX markers near the top (a section that is \input
-- elsewhere) is LaTeX, not plain TeX, so after/ftplugin/tex.lua runs for it.
vim.g.tex_flavor = "latex"

vim.opt.hlsearch = true
vim.keymap.set("n", "<Esc>", "<cmd>nohlsearch<CR>")

-- Arrow keys resize the focused window (a count multiplies the step, e.g. 5<Up>).
local function resize(cmd)
  return function()
    vim.cmd(cmd:format(2 * vim.v.count1))
  end
end
vim.keymap.set("n", "<Up>", resize("resize +%d"), { desc = "Increase window height" })
vim.keymap.set("n", "<Down>", resize("resize -%d"), { desc = "Decrease window height" })
vim.keymap.set("n", "<Right>", resize("vertical resize +%d"), { desc = "Increase window width" })
vim.keymap.set("n", "<Left>", resize("vertical resize -%d"), { desc = "Decrease window width" })

vim.api.nvim_create_autocmd({ "TextYankPost" }, {
  desc = "Highlight the text that is yanked",
  group = vim.api.nvim_create_augroup("highlight-yanked-text", { clear = true }),
  callback = function(ev)
    vim.highlight.on_yank()
  end,
})

vim.api.nvim_create_autocmd("FileType", {
  pattern = "qf",
  callback = function()
    vim.keymap.set("n", "dd", function()
      local current_idx = vim.fn.line(".")
      local qf_list = vim.fn.getqflist()
      table.remove(qf_list, current_idx)
      vim.fn.setqflist(qf_list, "r")
      local num_items = #qf_list
      if num_items > 0 then
        local target_line = math.min(current_idx, num_items)
        vim.api.nvim_win_set_cursor(0, { target_line, 0 })
      else
        vim.cmd("cclose")
      end
    end, { buffer = true, desc = "Delete item from quickfix list" })
  end,
})

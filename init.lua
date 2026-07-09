vim.notify("init.lua", vim.log.levels.INFO)

require("core.settings")
require("core.diagnostics")
require("core.lazy")

local lazy_opts = {
  rocks = {
    enabled = false,
  },
}

require("lazy").setup("plugins", lazy_opts)

local ok, err = pcall(vim.cmd.colorscheme, vim.g.colorscheme)
if not ok then
  vim.notify("Colorscheme '" .. vim.g.colorscheme .. "' does not exist", vim.log.levels.ERROR)
end

vim.api.nvim_create_autocmd('FileType', {
    pattern = 'qf',
    desc = 'Attach keymaps for quickfix list',
    callback = function()
        vim.keymap.set('n', 'dd', function()
            local qf_list = vim.fn.getqflist()

            local current_line_number = vim.fn.line('.')

            if qf_list[current_line_number] then
                table.remove(qf_list, current_line_number)

                vim.fn.setqflist(qf_list, 'r')

                local new_line_number = math.min(current_line_number, #qf_list)
                vim.fn.cursor(new_line_number, 1)
            end
        end, {
            buffer = true,
            noremap = true,
            silent = true,
            desc = 'Remove quickfix item under cursor',
        })
    end
})

-- Resize windows with Ctrl + arrow keys
vim.keymap.set("n", "<Up>", ":resize +2<CR>", { desc = "Increase window height" })
vim.keymap.set("n", "<Down>", ":resize -2<CR>", { desc = "Decrease window height" })
vim.keymap.set("n", "<Left>", ":vertical resize -2<CR>", { desc = "Decrease window width" })
vim.keymap.set("n", "<Right>", ":vertical resize +2<CR>", { desc = "Increase window width" })

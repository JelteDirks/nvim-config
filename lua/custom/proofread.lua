vim.notify("lua/custom/proofread.lua", vim.log.levels.INFO)

-- On-demand LLM proofreading for LaTeX buffers. Sends the visual selection (or
-- the current paragraph) to the `claude` CLI and shows the suggestions in a
-- scratch split. Nothing is sent until the keymap is used.

local M = {}

local prompt = table.concat({
  "You are proofreading a LaTeX document written in British English.",
  "Review the text below for spelling, grammar, clarity and style.",
  "Ignore LaTeX commands, math, labels and citation keys.",
  "Reply with a concise bullet list. For each issue quote the original text,",
  "then give the suggested rewrite and a one-line reason. If there are no issues, say so.",
}, " ")

local function get_text(is_visual)
  if is_visual then
    local s, e = vim.fn.getpos("v"), vim.fn.getpos(".")
    local lines = vim.fn.getregion(s, e, { type = vim.fn.mode() })
    vim.api.nvim_feedkeys(vim.keycode("<esc>"), "nx", false)
    return table.concat(lines, "\n")
  end
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local buf = vim.api.nvim_get_current_buf()
  local first, last = row, row
  local function blank(l)
    return vim.trim(vim.api.nvim_buf_get_lines(buf, l - 1, l, false)[1] or "") == ""
  end
  while first > 1 and not blank(first - 1) do
    first = first - 1
  end
  local total = vim.api.nvim_buf_line_count(buf)
  while last < total and not blank(last + 1) do
    last = last + 1
  end
  return table.concat(vim.api.nvim_buf_get_lines(buf, first - 1, last, false), "\n")
end

function M.run(is_visual)
  local text = get_text(is_visual)
  if vim.trim(text) == "" then
    return
  end
  local claude = require("custom.claude")
  claude.pick_model(function(choice)
    claude.run(text, choice, { prompt = prompt, label = "Proofreading with Claude" })
  end)
end

function M.attach(buf)
  vim.keymap.set("n", "<leader>lp", function()
    M.run(false)
  end, { buffer = buf, desc = "Proofread paragraph (Claude)" })
  vim.keymap.set("x", "<leader>lp", function()
    M.run(true)
  end, { buffer = buf, desc = "Proofread selection (Claude)" })
end

return M

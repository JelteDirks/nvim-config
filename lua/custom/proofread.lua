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

local function show(output)
  vim.cmd("botright 15new")
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "markdown"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(output, "\n"))
  vim.keymap.set("n", "q", "<cmd>close<cr>", { buffer = buf })
end

local models = { "sonnet", "opus", "haiku" }
local efforts = { "low", "medium", "high", "xhigh", "max" }

local function choices()
  local items, default = {}, 1
  for _, model in ipairs(models) do
    for _, effort in ipairs(efforts) do
      table.insert(items, { model = model, effort = effort, label = model .. " / " .. effort })
      if model == "sonnet" and effort == "medium" then
        default = #items
      end
    end
  end
  return items, default
end

local function ask(text)
  vim.notify("Proofreading with Claude...", vim.log.levels.INFO)
  return function(choice)
    vim.system(
      { "claude", "-p", "--model=" .. choice.model, "--effort=" .. choice.effort, prompt },
      { stdin = text, text = true },
      function(res)
        vim.schedule(function()
          if res.code ~= 0 then
            vim.notify("Proofread failed: " .. (res.stderr or ""), vim.log.levels.ERROR)
            return
          end
          show(res.stdout)
        end)
      end
    )
  end
end

function M.run(is_visual)
  local text = get_text(is_visual)
  if vim.trim(text) == "" then
    return
  end
  local pickers = require("telescope.pickers")
  local finders = require("telescope.finders")
  local conf = require("telescope.config").values
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")

  local items, default = choices()
  pickers
    .new(require("telescope.themes").get_dropdown({}), {
      prompt_title = "Claude model / effort",
      default_selection_index = default,
      finder = finders.new_table({
        results = items,
        entry_maker = function(item)
          return { value = item, display = item.label, ordinal = item.label }
        end,
      }),
      sorter = conf.generic_sorter({}),
      attach_mappings = function(prompt_bufnr)
        actions.select_default:replace(function()
          local entry = action_state.get_selected_entry()
          actions.close(prompt_bufnr)
          if entry then
            ask(text)(entry.value)
          end
        end)
        return true
      end,
    })
    :find()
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

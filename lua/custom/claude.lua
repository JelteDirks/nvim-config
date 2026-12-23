-- Shared helpers for talking to the `claude` CLI: a model/effort picker, a
-- runner and a scratch split to show the answer in.

local M = {}

-- The default (haiku / medium) must stay within the first rows: the dropdown
-- only shows ~11 results, and a preselected row below that is off-screen.
local models = { "haiku", "sonnet", "opus" }
local efforts = { "low", "medium", "high", "xhigh", "max" }

local function choices()
  local items, default = {}, 1
  for _, model in ipairs(models) do
    for _, effort in ipairs(efforts) do
      table.insert(items, { model = model, effort = effort, label = model .. " / " .. effort })
      if model == "haiku" and effort == "medium" then
        default = #items
      end
    end
  end
  return items, default
end

-- Opens a telescope picker and calls on_choice({ model, effort, label }).
function M.pick_model(on_choice)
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
            on_choice(entry.value)
          end
        end)
        return true
      end,
    })
    :find()
end

-- Shows text in a markdown scratch split; `q` closes it. With
-- split = "right" it opens as a full-height window on the right, with
-- soft-wrapped lines; otherwise a 15-line split at the bottom.
function M.show(output, split)
  if split == "right" then
    vim.cmd("botright " .. math.max(60, math.floor(vim.o.columns * 0.4)) .. "vnew")
    vim.wo.wrap = true
    vim.wo.linebreak = true
  else
    vim.cmd("botright 15new")
  end
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "markdown"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(output, "\n"))
  vim.keymap.set("n", "q", "<cmd>close<cr>", { buffer = buf })
end

-- Runs `claude -p` with `stdin` as input and shows the answer in a split.
-- opts: prompt (extra CLI argument), cwd, allowed_tools (list), system (text
-- appended to the system prompt), label, split ("right" for a vertical
-- split on the right; default is a split at the bottom).
function M.run(stdin, choice, opts)
  opts = opts or {}
  local cmd = { "claude", "-p", "--model=" .. choice.model, "--effort=" .. choice.effort }
  if opts.allowed_tools then
    table.insert(cmd, "--allowedTools=" .. table.concat(opts.allowed_tools, ","))
  end
  if opts.system then
    table.insert(cmd, "--append-system-prompt=" .. opts.system)
  end
  if opts.prompt then
    table.insert(cmd, opts.prompt)
  end

  local label = opts.label or "Asking Claude"
  vim.notify(label .. " (" .. choice.label .. ")...", vim.log.levels.INFO)
  vim.system(cmd, { stdin = stdin, text = true, cwd = opts.cwd }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        vim.notify(label .. " failed: " .. (res.stderr or ""), vim.log.levels.ERROR)
        return
      end
      M.show(res.stdout, opts.split)
    end)
  end)
end

return M

vim.notify("lua/custom/sift_dap.lua", vim.log.levels.INFO)

-- Pick a SIFT trace (*.sift, including git-ignored ones) with telescope, ask for
-- extra command line arguments, build the debug binary with `make debug` and
-- launch `<root>/build/debug/bin/dvrsim [args] <trace>` under lldb-dap (or codelldb).

local M = {}

M.program = "build/debug/bin/dvrsim"

local state_file = vim.fn.stdpath("state") .. "/sift_dap.json"

local function read_state()
  local fd = io.open(state_file, "r")
  if not fd then
    return { args = {} }
  end
  local ok, decoded = pcall(vim.json.decode, fd:read("*a"))
  fd:close()
  return ok and decoded or { args = {} }
end

local function save_state(state)
  local fd = io.open(state_file, "w")
  if fd then
    fd:write(vim.json.encode(state))
    fd:close()
  end
end

local function project_root()
  return vim.fs.root(0, ".git") or vim.fn.getcwd()
end

-- Split an argument string, honouring single and double quotes.
local function split_args(str)
  local args, current, quote = {}, nil, nil
  for char in str:gmatch(".") do
    if quote then
      if char == quote then
        quote = nil
      else
        current = current .. char
      end
    elseif char == '"' or char == "'" then
      quote = char
      current = current or ""
    elseif char:match("%s") then
      if current then
        table.insert(args, current)
        current = nil
      end
    else
      current = (current or "") .. char
    end
  end
  if current then
    table.insert(args, current)
  end
  return args
end

local function launch(trace, root)
  local state = read_state()
  local key = root .. ":" .. trace

  vim.ui.input({ prompt = "Arguments (before " .. trace .. "): ", default = state.args[key] or "" }, function(input)
    if input == nil then
      return
    end
    state.args[key] = input
    save_state(state)

    vim.notify("make debug...", vim.log.levels.INFO)
    vim.system({ "make", "debug" }, { cwd = root, text = true }, vim.schedule_wrap(function(result)
      if result.code ~= 0 then
        local output = (result.stdout or "") .. (result.stderr or "")
        vim.fn.setqflist({}, " ", {
          title = "make debug",
          lines = vim.split(output, "\n", { trimempty = true }),
          efm = vim.o.errorformat,
        })
        vim.cmd("copen")
        vim.notify("make debug failed, see quickfix", vim.log.levels.ERROR)
        return
      end

      local args = split_args(input)
      table.insert(args, trace)
      require("dap").run({
        name = "dvrsim " .. vim.fs.basename(trace),
        type = "lldb", -- lldb-dap if present, else codelldb (see nvim-dap.lua)
        request = "launch",
        program = root .. "/" .. M.program,
        args = args,
        cwd = root,
        stopOnEntry = false,
      })
    end))
  end)
end

function M.pick()
  local root = project_root()

  local pickers = require("telescope.pickers")
  local finders = require("telescope.finders")
  local conf = require("telescope.config").values
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")

  pickers.new({}, {
    prompt_title = "Debug dvrsim with trace",
    -- --no-ignore: traces are git-ignored.
    finder = finders.new_oneshot_job(
      { "fd", "--type", "f", "--extension", "sift", "--no-ignore", "--exclude", ".git" },
      { cwd = root }
    ),
    sorter = conf.generic_sorter({}),
    -- Traces are gigabytes of binary data; never preview them.
    previewer = false,
    attach_mappings = function(prompt_bufnr)
      actions.select_default:replace(function()
        local selection = action_state.get_selected_entry()
        actions.close(prompt_bufnr)
        if selection then
          launch(selection[1], root)
        end
      end)
      return true
    end,
  }):find()
end

return M

vim.notify("lua/custom/cmake_dap.lua", vim.log.levels.INFO)

-- Pick a CMake executable target (per configure preset) with telescope, build it
-- and launch it under lldb-dap (or codelldb). Targets are discovered through the CMake File API.

local M = {}

local CLIENT = "client-nvim"
local state_file = vim.fn.stdpath("state") .. "/cmake_dap.json"

local function read_json(path)
  local fd = io.open(path, "r")
  if not fd then
    return nil
  end
  local content = fd:read("*a")
  fd:close()
  local ok, decoded = pcall(vim.json.decode, content)
  return ok and decoded or nil
end

local function load_state()
  return read_json(state_file) or { args = {}, last = nil }
end

local function save_state(state)
  local fd = io.open(state_file, "w")
  if fd then
    fd:write(vim.json.encode(state))
    fd:close()
  end
end

local function project_root()
  local markers = { "CMakePresets.json", "CMakeUserPresets.json" }
  return vim.fs.root(0, markers) or vim.fs.root(vim.fn.getcwd(), markers)
end

function M.available()
  return project_root() ~= nil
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

-- Configure presets ------------------------------------------------------------

local function collect_presets(file, presets, seen)
  if seen[file] then
    return
  end
  seen[file] = true
  local data = read_json(file)
  if not data then
    return
  end
  local dir = vim.fs.dirname(file)
  for _, include in ipairs(data.include or {}) do
    local path = include:sub(1, 1) == "/" and include or (dir .. "/" .. include)
    collect_presets(path, presets, seen)
  end
  for _, preset in ipairs(data.configurePresets or {}) do
    presets[preset.name] = preset
  end
end

local function resolve_preset(presets, name, visited)
  visited = visited or {}
  local preset = presets[name]
  if not preset or visited[name] then
    return {}
  end
  visited[name] = true
  local resolved = { cacheVariables = {} }
  local inherits = preset.inherits
  if type(inherits) == "string" then
    inherits = { inherits }
  end
  -- Earlier entries in `inherits` take precedence, so apply them last.
  for i = #(inherits or {}), 1, -1 do
    local parent = resolve_preset(presets, inherits[i], visited)
    resolved.binaryDir = parent.binaryDir or resolved.binaryDir
    resolved.generator = parent.generator or resolved.generator
    resolved.cacheVariables = vim.tbl_extend("force", resolved.cacheVariables, parent.cacheVariables or {})
  end
  resolved.binaryDir = preset.binaryDir or resolved.binaryDir
  resolved.generator = preset.generator or resolved.generator
  resolved.cacheVariables = vim.tbl_extend("force", resolved.cacheVariables, preset.cacheVariables or {})
  return resolved
end

local function expand_macros(str, root, name, generator)
  local replacements = {
    sourceDir = root,
    sourceParentDir = vim.fs.dirname(root),
    sourceDirName = vim.fs.basename(root),
    presetName = name,
    generator = generator or "",
    hostSystemName = "Darwin",
    pathListSep = ":",
    dollar = "$",
  }
  str = str:gsub("%$env{([^}]*)}", function(var) return os.getenv(var) or "" end)
  str = str:gsub("%$penv{([^}]*)}", function(var) return os.getenv(var) or "" end)
  str = str:gsub("%${([^}]*)}", function(var) return replacements[var] end)
  return str
end

-- Returns { { name, binary_dir, build_type } } for every visible configure preset.
local function configure_presets(root)
  local listed = vim.system({ "cmake", "--list-presets=configure" }, { cwd = root, text = true }):wait()
  if listed.code ~= 0 then
    vim.notify("cmake --list-presets failed:\n" .. (listed.stderr or ""), vim.log.levels.ERROR)
    return {}
  end

  local presets = {}
  local seen = {}
  collect_presets(root .. "/CMakePresets.json", presets, seen)
  collect_presets(root .. "/CMakeUserPresets.json", presets, seen)

  local result = {}
  for name in listed.stdout:gmatch('\n%s+"([^"]+)"') do
    local preset = resolve_preset(presets, name)
    if preset.binaryDir then
      local binary_dir = expand_macros(preset.binaryDir, root, name, preset.generator)
      if binary_dir:sub(1, 1) ~= "/" then
        binary_dir = root .. "/" .. binary_dir
      end
      local build_type = preset.cacheVariables.CMAKE_BUILD_TYPE
      if type(build_type) == "table" then
        build_type = build_type.value
      end
      table.insert(result, { name = name, binary_dir = vim.fs.normalize(binary_dir), build_type = build_type })
    else
      vim.notify("preset '" .. name .. "' has no binaryDir, skipping", vim.log.levels.WARN)
    end
  end
  return result
end

-- CMake File API ---------------------------------------------------------------

local function ensure_query(binary_dir)
  local query_dir = binary_dir .. "/.cmake/api/v1/query/" .. CLIENT
  vim.fn.mkdir(query_dir, "p")
  local query = query_dir .. "/codemodel-v2"
  if not vim.uv.fs_stat(query) then
    local fd = io.open(query, "w")
    if fd then
      fd:close()
    end
  end
end

local function has_debug_flags(target, config_name)
  local found_fragment = false
  for _, group in ipairs(target.compileGroups or {}) do
    for _, fragment in ipairs(group.compileCommandFragments or {}) do
      found_fragment = true
      local flags = " " .. fragment.fragment .. " "
      for flag in flags:gmatch("%s(%-g[%w%-]*)") do
        if flag ~= "-g0" then
          return true
        end
      end
    end
  end
  if found_fragment then
    return false
  end
  return config_name == "Debug" or config_name == "RelWithDebInfo"
end

-- Returns a list of executable targets, or nil when the build dir has no reply yet.
local function read_targets(preset)
  local reply_dir = preset.binary_dir .. "/.cmake/api/v1/reply"
  local indexes = vim.fn.glob(reply_dir .. "/index-*.json", true, true)
  if #indexes == 0 then
    return nil
  end
  table.sort(indexes)
  local index = read_json(indexes[#indexes])
  local codemodel_ref = index and index.reply and index.reply[CLIENT] and index.reply[CLIENT]["codemodel-v2"]
  if not codemodel_ref or not codemodel_ref.jsonFile then
    return nil
  end
  local codemodel = read_json(reply_dir .. "/" .. codemodel_ref.jsonFile)
  if not codemodel then
    return nil
  end

  local multi_config = #codemodel.configurations > 1
  local targets = {}
  for _, config in ipairs(codemodel.configurations) do
    for _, ref in ipairs(config.targets) do
      local target = read_json(reply_dir .. "/" .. ref.jsonFile)
      if target and target.type == "EXECUTABLE" and target.artifacts and target.artifacts[1] then
        local program = target.artifacts[1].path
        if program:sub(1, 1) ~= "/" then
          program = codemodel.paths.build .. "/" .. program
        end
        local config_name = config.name ~= "" and config.name or preset.build_type or "no build type"
        table.insert(targets, {
          name = target.name,
          program = program,
          preset = preset.name,
          binary_dir = preset.binary_dir,
          config = config_name,
          multi_config = multi_config,
          debug = has_debug_flags(target, config_name),
        })
      end
    end
  end
  return targets
end

-- Running cmake ----------------------------------------------------------------

local function run_cmake(cmd, root, title, on_success)
  vim.notify(title .. "...", vim.log.levels.INFO)
  vim.system(cmd, { cwd = root, text = true }, vim.schedule_wrap(function(result)
    if result.code == 0 then
      on_success()
      return
    end
    local output = (result.stdout or "") .. (result.stderr or "")
    vim.fn.setqflist({}, " ", {
      title = title,
      lines = vim.split(output, "\n", { trimempty = true }),
      efm = vim.o.errorformat,
    })
    vim.cmd("copen")
    vim.notify(title .. " failed, see quickfix", vim.log.levels.ERROR)
  end))
end

local function launch(target, root)
  local state = load_state()
  local key = target.preset .. ":" .. target.config .. ":" .. target.name

  vim.ui.input({ prompt = "Arguments for " .. target.name .. ": ", default = state.args[key] or "" }, function(input)
    if input == nil then
      return
    end
    state.args[key] = input
    state.last = key
    save_state(state)

    local cmd = { "cmake", "--build", target.binary_dir, "--target", target.name }
    if target.multi_config then
      vim.list_extend(cmd, { "--config", target.config })
    end

    run_cmake(cmd, root, "Building " .. target.name, function()
      require("dap").run({
        name = target.name .. " (" .. target.preset .. ")",
        type = "lldb", -- lldb-dap if present, else codelldb (see nvim-dap.lua)
        request = "launch",
        program = target.program,
        args = split_args(input),
        cwd = root,
        stopOnEntry = false,
      })
    end)
  end)
end

-- Picker -----------------------------------------------------------------------

function M.pick()
  local root = project_root()
  if not root then
    vim.notify("no CMakePresets.json found", vim.log.levels.ERROR)
    return
  end

  local entries = {}
  for _, preset in ipairs(configure_presets(root)) do
    ensure_query(preset.binary_dir)
    local targets = read_targets(preset)
    if targets then
      vim.list_extend(entries, targets)
    else
      table.insert(entries, { preset = preset.name, configure = true, config = preset.build_type or "no build type" })
    end
  end

  if #entries == 0 then
    vim.notify("no executable targets found", vim.log.levels.WARN)
    return
  end

  -- Put the last launched target on top.
  local last = load_state().last
  table.sort(entries, function(a, b)
    local a_last = not a.configure and (a.preset .. ":" .. a.config .. ":" .. a.name) == last
    local b_last = not b.configure and (b.preset .. ":" .. b.config .. ":" .. b.name) == last
    if a_last ~= b_last then
      return a_last
    end
    if a.preset ~= b.preset then
      return a.preset < b.preset
    end
    return (a.name or "") < (b.name or "")
  end)

  local pickers = require("telescope.pickers")
  local finders = require("telescope.finders")
  local conf = require("telescope.config").values
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")
  local entry_display = require("telescope.pickers.entry_display")

  local displayer = entry_display.create({
    separator = "  ",
    items = { { width = 30 }, { width = 24 }, { width = 16 }, { remaining = true } },
  })

  pickers.new({}, {
    prompt_title = "Debug CMake target",
    finder = finders.new_table({
      results = entries,
      entry_maker = function(entry)
        local name, status, status_hl
        if entry.configure then
          name, status, status_hl = "<configure preset>", "not configured", "DiagnosticInfo"
        elseif entry.debug then
          name, status, status_hl = entry.name, "debug symbols", "DiagnosticOk"
        else
          name, status, status_hl = entry.name, "NO debug symbols", "DiagnosticWarn"
        end
        return {
          value = entry,
          ordinal = (entry.name or "") .. " " .. entry.preset .. " " .. entry.config,
          display = function()
            return displayer({
              { name, entry.configure and "Comment" or nil },
              { entry.preset, "TelescopeResultsIdentifier" },
              { entry.config, "Comment" },
              { status, status_hl },
            })
          end,
        }
      end,
    }),
    sorter = conf.generic_sorter({}),
    attach_mappings = function(prompt_bufnr)
      actions.select_default:replace(function()
        local selection = action_state.get_selected_entry()
        actions.close(prompt_bufnr)
        if not selection then
          return
        end
        local entry = selection.value
        if entry.configure then
          run_cmake({ "cmake", "--preset", entry.preset }, root, "Configuring " .. entry.preset, M.pick)
        else
          launch(entry, root)
        end
      end)
      return true
    end,
  }):find()
end

return M

vim.notify("after/ftplugin/swift.lua", vim.log.levels.INFO)

local bufnr = vim.api.nvim_get_current_buf()

-- Xcode indents Swift with 4 spaces. Without a .swift-format file,
-- sourcekit-lsp formats (grf) with these settings too, so both editors agree.
vim.opt_local.tabstop = 4
vim.opt_local.softtabstop = 4
vim.opt_local.shiftwidth = 4

local function nmap(lhs, rhs, opts)
  opts.buffer = bufnr
  vim.keymap.set("n", lhs, rhs, opts)
end

-- The SwiftPM package this file belongs to: the folder of the nearest Package.swift.
local function package_root()
  local manifest = vim.fs.find("Package.swift", {
    upward = true,
    path = vim.fs.dirname(vim.api.nvim_buf_get_name(bufnr)),
  })[1]
  if not manifest then
    vim.notify("No Package.swift above this file; no SwiftPM package to use", vim.log.levels.WARN)
  end
  return manifest and vim.fs.dirname(manifest)
end

nmap("<leader>xo", function()
  local line = vim.api.nvim_win_get_cursor(0)[1]
  vim.system({ "xed", "--line", tostring(line), vim.api.nvim_buf_get_name(bufnr) })
end, { desc = "Open file in Xcode at this line (xed)" })

-- The folder of the nearest Xcode project, workspace, buildServer.json or
-- Package.swift. Returns the folder and whether it is an Xcode project.
local function project_root()
  local marker = vim.fs.find(function(name)
    return name == "Package.swift" or name == "buildServer.json"
      or name:match("%.xcodeproj$") or name:match("%.xcworkspace$")
  end, { upward = true, path = vim.fs.dirname(vim.api.nvim_buf_get_name(bufnr)) })[1]
  if not marker then
    return nil
  end
  local root = vim.fs.dirname(marker)
  local is_xcode = vim.uv.fs_stat(root .. "/buildServer.json") ~= nil
    or #vim.fn.glob(root .. "/*.xcworkspace", false, true) > 0
    or #vim.fn.glob(root .. "/*.xcodeproj", false, true) > 0
  return root, is_xcode
end

-- Workspace and scheme that xcode-build-server is bound to, from buildServer.json.
local function bound_target(root)
  local file = io.open(root .. "/buildServer.json")
  if not file then
    return nil
  end
  local ok, config = pcall(vim.json.decode, file:read("*a"))
  file:close()
  if ok and config.kind == "xcode" and config.workspace and config.scheme then
    return { workspace = config.workspace, scheme = config.scheme }
  end
end

-- Asks for a scheme (if there is more than one) and binds xcode-build-server to
-- it, which writes buildServer.json. That file is then both the LSP's
-- configuration and the remembered build target.
local function select_target(root, on_done)
  -- A workspace contains the project(s), so prefer it.
  local containers = vim.fn.glob(root .. "/*.xcworkspace", false, true)
  local flag = "-workspace"
  if #containers == 0 then
    containers = vim.fn.glob(root .. "/*.xcodeproj", false, true)
    flag = "-project"
  end

  local function bind(container, scheme)
    vim.notify("xcode-build-server: binding " .. vim.fs.basename(container) .. " / " .. scheme, vim.log.levels.INFO)
    vim.system({ "xcode-build-server", "config", flag, container, "-scheme", scheme }, { cwd = root, text = true },
      vim.schedule_wrap(function(result)
        if result.code ~= 0 then
          vim.notify("xcode-build-server config failed:\n" .. result.stderr, vim.log.levels.ERROR)
          return
        end
        -- root_dir prefers the folder with buildServer.json, so let sourcekit-lsp start over there.
        pcall(vim.cmd, "LspRestart sourcekit")
        local target = bound_target(root)
        if target and on_done then
          on_done(target)
        end
      end))
  end

  local function pick_scheme(container)
    vim.notify("xcodebuild: listing schemes of " .. vim.fs.basename(container), vim.log.levels.INFO)
    vim.system({ "xcodebuild", "-list", "-json", flag, container }, { text = true }, vim.schedule_wrap(function(result)
      -- xcodebuild can print warnings before the JSON.
      local json = result.stdout:sub((result.stdout:find("{")) or 1)
      local ok, list = pcall(vim.json.decode, json)
      local schemes = ok and (list.workspace or list.project or {}).schemes or {}
      if #schemes == 0 then
        vim.notify("xcodebuild: no schemes found in " .. container .. "\n" .. result.stderr, vim.log.levels.ERROR)
      elseif #schemes == 1 then
        bind(container, schemes[1])
      else
        vim.ui.select(schemes, { prompt = "Scheme" }, function(scheme)
          if scheme then
            bind(container, scheme)
          end
        end)
      end
    end))
  end

  if #containers == 1 then
    pick_scheme(containers[1])
  else
    vim.ui.select(containers, { prompt = "Xcode project", format_item = vim.fs.basename }, function(container)
      if container then
        pick_scheme(container)
      end
    end)
  end
end

-- Runs an Xcode action with the workspace and scheme from buildServer.json,
-- binding a scheme first if there is none. Returns false outside Xcode projects.
local function with_target(callback)
  local root, is_xcode = project_root()
  if not is_xcode then
    return false
  end
  local target = bound_target(root)
  if target then
    callback(target)
  else
    select_target(root, callback)
  end
  return true
end

-- The simulator to build, test and run for, as { name, udid }; nil means this
-- Mac. Kept in a global so all Swift buffers share it for the session.
local function destination()
  local simulator = vim.g.xcode_simulator
  return simulator and ("id=" .. simulator.udid) or "platform=macOS"
end

local function destination_name()
  local simulator = vim.g.xcode_simulator
  return simulator and simulator.name or "My Mac"
end

local function xcodebuild_args(target)
  return { "-workspace", target.workspace, "-scheme", target.scheme, "-destination", destination() }
end

local function shell_join(args)
  return table.concat(vim.tbl_map(vim.fn.shellescape, args), " ")
end

local function terminal(cmd)
  vim.cmd("botright new")
  vim.fn.jobstart(cmd, { term = true })
end

local function xcodebuild(action, target)
  vim.notify("xcodebuild " .. action .. ": " .. target.scheme .. " on " .. destination_name(), vim.log.levels.INFO)
  terminal("xcodebuild " .. shell_join(xcodebuild_args(target)) .. " " .. action)
end

-- Builds the scheme, then starts its app: on this Mac by running the executable,
-- in a simulator with simctl. Either way the app's output shows in the terminal.
local function xcode_run(target)
  local args = xcodebuild_args(target)
  vim.notify("xcodebuild: reading build settings for " .. destination_name(), vim.log.levels.INFO)
  vim.system(vim.list_extend({ "xcodebuild", "-showBuildSettings", "-json" }, args), { text = true },
    vim.schedule_wrap(function(result)
      local ok, targets = pcall(vim.json.decode, result.stdout:sub((result.stdout:find("%[")) or 1))
      local settings
      for _, t in ipairs(ok and targets or {}) do
        if t.buildSettings.PRODUCT_TYPE == "com.apple.product-type.application" then
          settings = t.buildSettings
          break
        end
      end
      if not settings then
        vim.notify("xcodebuild: scheme " .. target.scheme .. " builds no app\n" .. result.stderr, vim.log.levels.ERROR)
        return
      end

      local build = "xcodebuild " .. shell_join(args) .. " build"
      local launch
      local simulator = vim.g.xcode_simulator
      if simulator then
        local udid = vim.fn.shellescape(simulator.udid)
        local app = vim.fn.shellescape(settings.TARGET_BUILD_DIR .. "/" .. settings.WRAPPER_NAME)
        -- boot fails when the simulator is already booted; that is fine.
        launch = "{ xcrun simctl boot " .. udid .. " 2>/dev/null; true; }"
          .. " && open -a Simulator"
          .. " && xcrun simctl install " .. udid .. " " .. app
          .. " && xcrun simctl launch --console-pty --terminate-running-process " .. udid .. " "
          .. vim.fn.shellescape(settings.PRODUCT_BUNDLE_IDENTIFIER)
      else
        launch = vim.fn.shellescape(settings.TARGET_BUILD_DIR .. "/" .. settings.EXECUTABLE_PATH)
      end
      vim.notify("xcodebuild run: " .. target.scheme .. " on " .. destination_name(), vim.log.levels.INFO)
      terminal(build .. " && " .. launch)
    end))
end

-- Telescope picker over this Mac and every available simulator.
local function pick_destination()
  local function simctl_list(kind)
    local result = vim.system({ "xcrun", "simctl", "list", "-j", kind, "available" }, { text = true }):wait()
    local ok, list = pcall(vim.json.decode, result.stdout)
    return ok and list[kind] or nil
  end
  local devices, runtimes = simctl_list("devices"), simctl_list("runtimes")
  if not devices or not runtimes then
    vim.notify("xcrun simctl list failed", vim.log.levels.ERROR)
    return
  end

  local simulators = {}
  for _, runtime in ipairs(runtimes) do
    for _, device in ipairs(devices[runtime.identifier] or {}) do
      table.insert(simulators, {
        name = device.name .. " (" .. runtime.name .. ")",
        udid = device.udid,
        platform = runtime.platform or runtime.name,
        version = vim.version.parse(runtime.version, { strict = false }),
        booted = device.state == "Booted",
      })
    end
  end
  -- Newest OS first within a platform, then by device name.
  table.sort(simulators, function(a, b)
    if a.platform ~= b.platform then
      return a.platform < b.platform
    end
    if a.version and b.version and a.version ~= b.version then
      return a.version > b.version
    end
    return a.name < b.name
  end)
  table.insert(simulators, 1, { name = "My Mac" })

  local current = vim.g.xcode_simulator and vim.g.xcode_simulator.udid
  local pickers = require("telescope.pickers")
  local finders = require("telescope.finders")
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")
  pickers.new(require("telescope.themes").get_dropdown(), {
    prompt_title = "Run destination (now: " .. destination_name() .. ")",
    finder = finders.new_table({
      results = simulators,
      entry_maker = function(simulator)
        local marker = simulator.udid == current and "● " or "  "
        return {
          value = simulator,
          display = marker .. simulator.name .. (simulator.booted and "  [booted]" or ""),
          ordinal = simulator.name,
        }
      end,
    }),
    sorter = require("telescope.config").values.generic_sorter({}),
    attach_mappings = function(prompt_bufnr)
      actions.select_default:replace(function()
        local entry = action_state.get_selected_entry()
        actions.close(prompt_bufnr)
        if not entry then
          return
        end
        local simulator = entry.value
        vim.g.xcode_simulator = simulator.udid and { name = simulator.name, udid = simulator.udid } or nil
        vim.notify("Xcode destination: " .. destination_name(), vim.log.levels.INFO)
      end)
      return true
    end,
  }):find()
end

-- The tests declared at the top level of this file: XCTestCase subclasses, Swift
-- Testing suites (with @Suite or just containing @Test) and extensions adding
-- tests, as { name }, plus free @Test functions, as { name, func = true }.
local function file_tests()
  local ok, parser = pcall(vim.treesitter.get_parser, bufnr, "swift")
  if not ok or not parser then
    vim.notify("No Swift treesitter parser to find the tests in this file", vim.log.levels.ERROR)
    return {}
  end
  local tests, seen = {}, {}
  for node in parser:parse()[1]:root():iter_children() do
    local name = node:field("name")[1]
    local text = vim.treesitter.get_node_text(node, bufnr)
    local header, body = text:match("^([^{]*)(.*)$")
    local is_test
    if node:type() == "class_declaration" then
      is_test = header:find("XCTestCase") or header:find("@Suite")
        or body:find("@Test") or body:find("func%s+test")
    elseif node:type() == "function_declaration" then
      is_test = header:find("@Test")
    end
    if is_test and name then
      local test = { name = vim.treesitter.get_node_text(name, bufnr), func = node:type() == "function_declaration" }
      if not seen[test.name] then
        seen[test.name] = true
        table.insert(tests, test)
      end
    end
  end
  return tests
end

-- The Xcode test target this file belongs to. Xcode names a target's folder
-- after it, so this is the nearest folder named like one of the project's
-- targets. Workspaces do not list targets; then the nearest folder is used.
local function test_target(target, callback)
  local folders = {}
  for dir in vim.fs.parents(vim.api.nvim_buf_get_name(bufnr)) do
    table.insert(folders, vim.fs.basename(dir))
  end
  local project = target.workspace:match("^(.*%.xcodeproj)/project%.xcworkspace$")
  if not project then
    callback(folders[1])
    return
  end
  vim.system({ "xcodebuild", "-list", "-json", "-project", project }, { text = true }, vim.schedule_wrap(function(result)
    local ok, list = pcall(vim.json.decode, result.stdout:sub((result.stdout:find("{")) or 1))
    local targets = ok and list.project and list.project.targets or {}
    for _, folder in ipairs(folders) do
      if vim.tbl_contains(targets, folder) then
        callback(folder)
        return
      end
    end
    vim.ui.select(targets, { prompt = "Test target of this file" }, function(choice)
      if choice then
        callback(choice)
      end
    end)
  end))
end

nmap("<leader>xb", function()
  if with_target(function(target) xcodebuild("build", target) end) then
    return
  end
  local root = package_root()
  if not root then
    return
  end
  vim.notify("swift build: " .. root, vim.log.levels.INFO)
  vim.system({ "xcrun", "swift", "build", "--package-path", root }, { text = true }, vim.schedule_wrap(function(result)
    -- swift build colours its output even when piped; quickfix needs plain text.
    local output = (result.stdout .. result.stderr):gsub("\27%[[%d;]*m", "")
    vim.fn.setqflist({}, " ", {
      title = "swift build",
      lines = vim.split(output, "\n"),
      efm = "%f:%l:%c: %trror: %m,%f:%l:%c: %tarning: %m,%f:%l:%c: %tote: %m,%-G%.%#",
    })
    if result.code == 0 then
      vim.notify("swift build: succeeded", vim.log.levels.INFO)
    else
      vim.notify("swift build: failed, see the quickfix list", vim.log.levels.ERROR)
      vim.cmd("copen")
    end
  end))
end, { desc = "Build: xcodebuild (terminal) or swift build (quickfix)" })

nmap("<leader>xr", function()
  if not with_target(xcode_run) then
    vim.notify("No Xcode project or workspace above this file", vim.log.levels.WARN)
  end
end, { desc = "Build and run the app on the selected destination (terminal)" })

nmap("<leader>xd", pick_destination, { desc = "Select Xcode destination: My Mac or a simulator" })

nmap("<leader>xs", function()
  local root, is_xcode = project_root()
  if not is_xcode then
    vim.notify("No Xcode project or workspace above this file", vim.log.levels.WARN)
    return
  end
  select_target(root)
end, { desc = "Select Xcode scheme (rewrites buildServer.json)" })

nmap("<leader>xt", function()
  if with_target(function(target) xcodebuild("test", target) end) then
    return
  end
  local root = package_root()
  if not root then
    return
  end
  vim.cmd("botright split | terminal xcrun swift test --package-path " .. vim.fn.shellescape(root))
end, { desc = "Test: xcodebuild test or swift test (terminal)" })

nmap("<leader>xT", function()
  local tests = file_tests()
  if #tests == 0 then
    vim.notify("No tests found in this file", vim.log.levels.WARN)
    return
  end
  local names = table.concat(vim.tbl_map(function(t) return t.name end, tests), ", ")

  if with_target(function(target)
    test_target(target, function(test_target_name)
      -- Test identifiers are Target/Type, or Target/function() for free @Test functions.
      local only = vim.tbl_map(function(t)
        return "-only-testing:" .. test_target_name .. "/" .. t.name .. (t.func and "()" or "")
      end, tests)
      vim.notify("xcodebuild test: " .. names .. " on " .. destination_name(), vim.log.levels.INFO)
      terminal("xcodebuild " .. shell_join(xcodebuild_args(target)) .. " test " .. shell_join(only))
    end)
  end) then
    return
  end

  local root = package_root()
  if not root then
    return
  end
  -- --filter matches Module.Type/test or Module.function(), so anchor on the
  -- dot before the name and the / or ( after it.
  local args = { "xcrun", "swift", "test", "--package-path", root }
  for _, t in ipairs(tests) do
    vim.list_extend(args, { "--filter", "\\." .. t.name .. (t.func and "\\(" or "/") })
  end
  vim.notify("swift test: " .. names, vim.log.levels.INFO)
  terminal(shell_join(args))
end, { desc = "Test the tests in this file: xcodebuild or swift test (terminal)" })

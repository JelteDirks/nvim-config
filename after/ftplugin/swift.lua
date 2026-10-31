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

local function xcodebuild(root, target)
  vim.cmd("botright split | terminal xcodebuild -workspace " .. vim.fn.shellescape(target.workspace)
    .. " -scheme " .. vim.fn.shellescape(target.scheme) .. " build")
end

nmap("<leader>xb", function()
  local root, is_xcode = project_root()
  if is_xcode then
    local target = bound_target(root)
    if target then
      xcodebuild(root, target)
    else
      select_target(root, function(t) xcodebuild(root, t) end)
    end
    return
  end
  root = package_root()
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

nmap("<leader>xs", function()
  local root, is_xcode = project_root()
  if not is_xcode then
    vim.notify("No Xcode project or workspace above this file", vim.log.levels.WARN)
    return
  end
  select_target(root)
end, { desc = "Select Xcode scheme (rewrites buildServer.json)" })

nmap("<leader>xt", function()
  local root = package_root()
  if not root then
    return
  end
  vim.cmd("botright split | terminal xcrun swift test --package-path " .. vim.fn.shellescape(root))
end, { desc = "Run swift test for this SwiftPM package (terminal)" })

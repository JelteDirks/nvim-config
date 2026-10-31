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
    vim.notify("No Package.swift above this file; build app targets in Xcode or with xcodebuild", vim.log.levels.WARN)
  end
  return manifest and vim.fs.dirname(manifest)
end

nmap("<leader>xo", function()
  local line = vim.api.nvim_win_get_cursor(0)[1]
  vim.system({ "xed", "--line", tostring(line), vim.api.nvim_buf_get_name(bufnr) })
end, { desc = "Open file in Xcode at this line (xed)" })

nmap("<leader>xb", function()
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
end, { desc = "Build this SwiftPM package into the quickfix list" })

nmap("<leader>xt", function()
  local root = package_root()
  if not root then
    return
  end
  vim.cmd("botright split | terminal xcrun swift test --package-path " .. vim.fn.shellescape(root))
end, { desc = "Run swift test for this SwiftPM package (terminal)" })

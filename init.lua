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

local pipe_path = vim.fn.stdpath("cache") .. "/nvim-server.pipe"

local function server_running(path)
  if vim.fn.filereadable(path) == 0 then
    return false
  end

  -- Try connecting via jobstart
  local ok = pcall(vim.fn.sockconnect, "pipe", path, { rpc = false })
  return ok
end

if not server_running(pipe_path) then
  -- Remove stale socket if present
  if vim.fn.filereadable(pipe_path) == 1 then
    vim.fn.delete(pipe_path)
  end

  vim.fn.serverstart(pipe_path)
end

vim.env.NVIM = pipe_path

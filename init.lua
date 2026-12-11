vim.notify("init.lua", vim.log.levels.INFO)

require("core.settings")
require("core.diagnostics")
require("core.filetypes")
require("core.lazy")

local lazy_opts = {
  rocks = {
    enabled = false,
  },
}

require("lazy").setup("plugins", lazy_opts)

require("custom.ask").setup()

local ok, err = pcall(vim.cmd.colorscheme, vim.g.colorscheme)
if not ok then
  vim.notify("Colorscheme '" .. vim.g.colorscheme .. "' does not exist", vim.log.levels.ERROR)
end

local pipe_path = vim.fn.stdpath("cache") .. "/nvim-server.pipe"

local function server_running(path)
  if not vim.uv.fs_stat(path) then
    return false
  end

  local ok, chan = pcall(vim.fn.sockconnect, "pipe", path, { rpc = false })
  if ok and chan > 0 then
    vim.fn.chanclose(chan)
    return true
  end
  return false
end

-- Claim the shared pipe (used by Skim's inverse search) unless another
-- instance already owns it.
local function claim_server()
  if vim.tbl_contains(vim.fn.serverlist(), pipe_path) or server_running(pipe_path) then
    return
  end

  -- Remove stale socket if present
  if vim.uv.fs_stat(pipe_path) then
    vim.fn.delete(pipe_path)
  end

  vim.fn.serverstart(pipe_path)
  vim.env.NVIM = pipe_path
end

claim_server()

-- Retry when a LaTeX file is opened, so this instance takes over the pipe
-- once the instance that owned it has exited.
vim.api.nvim_create_autocmd("FileType", {
  pattern = "tex",
  callback = claim_server,
})

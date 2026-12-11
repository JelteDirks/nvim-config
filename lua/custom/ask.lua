vim.notify("lua/custom/ask.lua", vim.log.levels.INFO)

-- <leader>ai: ask Claude a question about the current line or the visual
-- selection. Opens a popup to type the question (normal-mode <CR> sends it),
-- then a model picker, then runs `claude -p` read-only from the project root.
--
-- Prompt sent to Claude:
--   question about <path>:<from>-<to>: <question>
--   <selected text, or the current line>

local M = {}

local root_markers = { ".git", "Makefile", "CMakeLists.txt", "Cargo.toml", "package.json", "Package.swift" }

-- Returns { text, from, to } for the cursor line or the visual selection.
local function get_context(is_visual)
  if is_visual then
    local mode = vim.fn.mode()
    local s, e = vim.fn.getpos("v"), vim.fn.getpos(".")
    local lines = vim.fn.getregion(s, e, { type = mode })
    vim.api.nvim_feedkeys(vim.keycode("<esc>"), "nx", false)
    local from, to = math.min(s[2], e[2]), math.max(s[2], e[2])
    return { text = table.concat(lines, "\n"), from = from, to = to }
  end
  local row = vim.api.nvim_win_get_cursor(0)[1]
  return { text = vim.api.nvim_get_current_line(), from = row, to = row }
end

-- Returns the project root and the file's path relative to it (nil if unnamed).
local function locate(buf)
  local file = vim.api.nvim_buf_get_name(buf)
  if file == "" then
    return vim.fn.getcwd(), nil
  end
  local root = vim.fs.root(buf, root_markers) or vim.fs.dirname(file)
  local rel = file
  if file:sub(1, #root + 1) == root .. "/" then
    rel = file:sub(#root + 2)
  end
  return root, rel
end

local function header(rel, ctx)
  local lines = ctx.from == ctx.to and tostring(ctx.from) or (ctx.from .. "-" .. ctx.to)
  if rel then
    return "question about " .. rel .. ":" .. lines
  end
  return "question about line" .. (ctx.from == ctx.to and " " or "s ") .. lines
end

-- Names the language servers Neovim has attached to this buffer, so Claude
-- knows the file has LSP support. Claude's own LSP tool starts its own server
-- (via a Claude Code LSP plugin); it does not connect to Neovim's.
local function lsp_hint(buf)
  local names = {}
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = buf })) do
    table.insert(names, client.name)
  end
  if #names == 0 then
    return nil
  end
  return "The editor has these language servers attached to the file in question: "
    .. table.concat(names, ", ")
    .. ". If the LSP tool is available for this file, prefer it over Grep for definitions,"
    .. " references, hover/type info and symbols; fall back to Grep/Read if it is not."
end

-- Opens a read-only float showing the selected text, highlighted like the
-- source buffer. Returns the window id.
local function open_preview(text, ft, layout)
  local pbuf = vim.api.nvim_create_buf(false, true)
  vim.bo[pbuf].bufhidden = "wipe"
  vim.api.nvim_buf_set_lines(pbuf, 0, -1, false, text)
  vim.bo[pbuf].modifiable = false
  -- Highlight without setting 'filetype', so no FileType autocmds (LSP, etc.) fire.
  local lang = vim.treesitter.language.get_lang(ft) or ft
  if not pcall(vim.treesitter.start, pbuf, lang) then
    vim.bo[pbuf].syntax = ft
  end

  local pwin = vim.api.nvim_open_win(pbuf, false, {
    relative = "editor",
    width = layout.width,
    height = layout.height,
    row = layout.row,
    col = layout.col,
    style = "minimal",
    border = "rounded",
    focusable = false,
    title = " selection ",
    title_pos = "center",
    footer = layout.truncated and (" +" .. layout.truncated .. " more lines ") or nil,
    footer_pos = layout.truncated and "right" or nil,
  })
  vim.wo[pwin].wrap = false
  return pwin
end

local function open_popup(title, preview, on_submit)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "markdown"

  local width = math.min(100, math.floor(vim.o.columns * 0.7))
  local height = math.min(12, math.floor(vim.o.lines * 0.4))
  local col = math.floor((vim.o.columns - width) / 2)

  -- Stack the selection preview above the input box; center both together.
  local text = vim.split(preview.text, "\n", { plain = true })
  local max_ph = math.max(1, math.floor(vim.o.lines * 0.35))
  local ph = math.min(#text, max_ph)
  local total = (ph + 2) + (height + 2)
  local top = math.max(0, math.floor((vim.o.lines - total) / 2) - 1)
  local pwin = open_preview(text, preview.ft, {
    width = width,
    height = ph,
    row = top,
    col = col,
    truncated = #text > ph and (#text - ph) or nil,
  })

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = top + ph + 2,
    col = col,
    style = "minimal",
    border = "rounded",
    title = " " .. title .. " ",
    title_pos = "center",
    footer = " <CR> send · q cancel ",
    footer_pos = "right",
  })
  vim.wo[win].wrap = true

  -- Close the preview whenever the input window goes away (also via :q).
  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(win),
    once = true,
    callback = function()
      if vim.api.nvim_win_is_valid(pwin) then
        vim.api.nvim_win_close(pwin, true)
      end
    end,
  })

  local function close()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end

  vim.keymap.set("n", "<CR>", function()
    local question = vim.trim(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"))
    close()
    if question ~= "" then
      vim.schedule(function()
        on_submit(question)
      end)
    end
  end, { buffer = buf, desc = "Send question to Claude" })
  vim.keymap.set("n", "q", close, { buffer = buf, desc = "Cancel" })
  vim.keymap.set("n", "<Esc>", close, { buffer = buf, desc = "Cancel" })

  vim.cmd("startinsert")
end

function M.run(is_visual)
  local buf = vim.api.nvim_get_current_buf()
  local ctx = get_context(is_visual)
  local root, rel = locate(buf)
  local title = header(rel, ctx)
  local system = lsp_hint(buf)
  local preview = { text = ctx.text, ft = vim.bo[buf].filetype }

  open_popup(title, preview, function(question)
    local prompt = title .. ": " .. question .. "\n" .. ctx.text
    local claude = require("custom.claude")
    claude.pick_model(function(choice)
      claude.run(prompt, choice, {
        cwd = root,
        allowed_tools = { "Read", "Grep", "Glob", "LSP" },
        system = system,
        label = "Asking Claude",
        split = "right",
      })
    end)
  end)
end

function M.setup()
  vim.keymap.set("n", "<leader>ai", function()
    M.run(false)
  end, { desc = "Ask Claude about this line" })
  vim.keymap.set("x", "<leader>ai", function()
    M.run(true)
  end, { desc = "Ask Claude about the selection" })
end

return M

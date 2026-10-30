vim.notify("lua/custom/zotero.lua", vim.log.levels.INFO)

-- Zotero integration for LaTeX buffers. Better BibTeX keeps one auto-exported
-- .bib of the whole Zotero library up to date; this module symlinks that file
-- into LaTeX projects, offers a picker to insert citations and opens the PDF of
-- a citation in Zotero.

local M = {}

-- File Better BibTeX auto-exports "My Library" to (Keep updated: on change).
M.library = vim.fn.expand("~/Zotero/library.bib")
-- Name of the symlink created next to the document. Referencing it with
-- \addbibresource{zotero.bib} or \bibliography{zotero} links it automatically.
M.link_name = "zotero.bib"

local cache = { mtime = nil, entries = {} }
local linked = {}
local watcher

local function clean(value)
  return vim.trim((value:gsub("[{}]", ""):gsub("%s+", " ")))
end

local function parse_fields(body)
  local fields = {}
  local pos = 1
  while true do
    local _, name_end, name = body:find("([%w_%-]+)%s*=%s*", pos)
    if not name_end then
      break
    end

    local start = name_end + 1
    local first = body:sub(start, start)
    local value, stop
    if first == "{" then
      local s, e = body:find("^%b{}", start)
      if not s then
        break
      end
      value, stop = body:sub(s + 1, e - 1), e
    elseif first == '"' then
      local e = body:find('"', start + 1, true)
      if not e then
        break
      end
      value, stop = body:sub(start + 1, e - 1), e
    else
      local s, e = body:find("^[^,}]+", start)
      if not s then
        break
      end
      value, stop = vim.trim(body:sub(s, e)), e
    end

    fields[name:lower()] = value
    pos = stop + 1
  end
  return fields
end

local function parse(text)
  local entries = {}
  local pos = 1
  while true do
    local s, e, kind = text:find("@(%a+)%s*{", pos)
    if not s then
      break
    end

    local bs, be = text:find("^%b{}", e)
    if not bs then
      break
    end

    kind = kind:lower()
    if kind ~= "comment" and kind ~= "string" and kind ~= "preamble" then
      local key, rest = text:sub(bs + 1, be - 1):match("^%s*([^,%s]+)%s*,(.*)$")
      if key then
        table.insert(entries, { key = key, kind = kind, fields = parse_fields(rest), raw = text:sub(s, be) })
      end
    end
    pos = be + 1
  end
  return entries
end

function M.entries()
  local stat = vim.uv.fs_stat(M.library)
  if not stat then
    vim.notify(("Zotero library not found at %s; set up the Better BibTeX auto-export"):format(M.library),
      vim.log.levels.WARN)
    return {}
  end

  local mtime = stat.mtime.sec .. "." .. stat.mtime.nsec
  if cache.mtime ~= mtime then
    local fd = io.open(M.library, "r")
    if not fd then
      return cache.entries
    end
    cache.entries = parse(fd:read("*a"))
    cache.mtime = mtime
    fd:close()
  end
  return cache.entries
end

local function short_authors(author)
  if not author then
    return ""
  end
  local names = vim.split(author, "%s+and%s+")
  local first = clean(names[1])
  first = first:match("^([^,]+),") or first:match("(%S+)$") or first
  return #names > 1 and first .. " et al." or first
end

-- Zotero stores attachments in storage/<attachment key>/, which lets us open
-- the PDF in Zotero's own reader so annotations stay in Zotero.
local function zotero_uri(entry)
  for part in (entry.fields.file or ""):gmatch("[^;]+") do
    local path = part:match("(/.-%.[pP][dD][fF])")
    local attachment = path and path:match("/storage/(%w+)/")
    if attachment then
      return "zotero://open-pdf/library/items/" .. attachment
    end
  end
  return "zotero://select/items/@" .. entry.key
end

function M.open(entry)
  vim.ui.open(zotero_uri(entry))
end

local function key_under_cursor()
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1
  local pattern = "[%w_:%-%.%+/]"
  local s, e = col, col
  while s > 1 and line:sub(s - 1, s - 1):match(pattern) do
    s = s - 1
  end
  while e <= #line and line:sub(e, e):match(pattern) do
    e = e + 1
  end
  return line:sub(s, e - 1)
end

function M.open_under_cursor()
  local key = key_under_cursor()
  for _, entry in ipairs(M.entries()) do
    if entry.key == key then
      return M.open(entry)
    end
  end
  vim.notify(("No Zotero entry for '%s'"):format(key), vim.log.levels.WARN)
end

-- Insert keys at (row, col): inside an open \cite{...} only the keys are
-- added, anywhere else a full \cite{...} is inserted.
local function insert_keys(win, row, col, keys, insert_mode)
  local buf = vim.api.nvim_win_get_buf(win)
  local line = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1]
  local before = line:sub(1, col)

  local text
  if before:match("\\%a*cite%a*%*?[^{}]*{[^}]*$") then
    local prev = before:sub(-1)
    text = (prev == "{" or prev == "," or prev:match("%s")) and keys or "," .. keys
  else
    text = "\\cite{" .. keys .. "}"
  end

  vim.api.nvim_buf_set_text(buf, row - 1, col, row - 1, col, { text })
  vim.api.nvim_set_current_win(win)
  vim.api.nvim_win_set_cursor(win, { row, col + #text })

  if insert_mode then
    if col >= #line then
      vim.cmd("startinsert!")
    else
      vim.cmd.startinsert()
    end
  end
end

function M.pick()
  local entries = M.entries()
  if #entries == 0 then
    return
  end

  local win = vim.api.nvim_get_current_win()
  local insert_mode = vim.api.nvim_get_mode().mode:sub(1, 1) == "i"
  local row, col = unpack(vim.api.nvim_win_get_cursor(win))
  if insert_mode then
    vim.cmd.stopinsert()
  else
    col = math.min(col + 1, #vim.api.nvim_get_current_line())
  end

  local items = {}
  for _, entry in ipairs(entries) do
    local fields = entry.fields
    local authors = short_authors(fields.author or fields.editor)
    local year = fields.year or (fields.date or ""):match("%d%d%d%d") or ""
    local title = clean(fields.title or "")
    table.insert(items, {
      text = table.concat({ entry.key, authors, year, title }, " "),
      entry = entry,
      label = ("%s (%s)"):format(authors, year),
      title = title,
      preview = { text = entry.raw, ft = "bib" },
    })
  end

  require("snacks").picker.pick({
    title = "Zotero",
    items = items,
    preview = "preview",
    format = function(item)
      return {
        { item.entry.key, "Special" },
        { " " },
        { item.label, "Comment" },
        { " " },
        { item.title },
      }
    end,
    confirm = function(picker)
      local keys = vim.tbl_map(function(item)
        return item.entry.key
      end, picker:selected({ fallback = true }))
      picker:close()
      if #keys > 0 then
        vim.schedule(function()
          insert_keys(win, row, col, table.concat(keys, ","), insert_mode)
        end)
      end
    end,
    actions = {
      open_pdf = function(_, item)
        if item then
          M.open(item.entry)
        end
      end,
    },
    win = {
      input = {
        keys = {
          ["<c-o>"] = { "open_pdf", mode = { "n", "i" }, desc = "Open PDF in Zotero" },
        },
      },
    },
  })
end

-- Bibliography files a document references, resolved against its directory.
local function referenced_bibs(buf, dir)
  local bibs = {}
  for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    local code = line:gsub("\\%%", ""):match("^[^%%]*")
    for resource in code:gmatch("\\addbibresource[^{]*{([^}]+)}") do
      table.insert(bibs, resource)
    end
    for list in code:gmatch("\\bibliography%s*{([^}]+)}") do
      for name in list:gmatch("[^,%s]+") do
        table.insert(bibs, name:match("%.bib$") and name or name .. ".bib")
      end
    end
  end

  return vim.tbl_map(function(bib)
    return bib:sub(1, 1) == "/" and bib or vim.fs.normalize(vim.fs.joinpath(dir, bib))
  end, bibs)
end

local function create_link(path)
  if not vim.uv.fs_lstat(path) then
    if not vim.uv.fs_stat(M.library) then
      vim.notify(("Zotero library not found at %s; set up the Better BibTeX auto-export"):format(M.library),
        vim.log.levels.WARN)
      return
    end
    local ok, err = vim.uv.fs_symlink(M.library, path)
    if not ok then
      vim.notify(("Could not link %s: %s"):format(path, err), vim.log.levels.ERROR)
      return
    end
    vim.notify(("Linked %s -> %s"):format(path, M.library))
  end

  if vim.uv.fs_realpath(path) == vim.uv.fs_realpath(M.library) then
    linked[path] = true
  end
end

-- Link the library into the project. Automatically this only happens for
-- documents that reference M.link_name; `manual` links it regardless.
function M.link(buf, manual)
  local file = vim.api.nvim_buf_get_name(buf)
  if file == "" then
    return
  end
  local dir = vim.fs.dirname(file)

  local referenced = false
  for _, path in ipairs(referenced_bibs(buf, dir)) do
    if vim.fs.basename(path) == M.link_name then
      referenced = true
      create_link(path)
    end
  end

  if manual and not referenced then
    create_link(vim.fs.joinpath(dir, M.link_name))
    vim.notify(("Add \\addbibresource{%s} (biblatex) or \\bibliography{%s} to the preamble"):format(
      M.link_name, M.link_name:gsub("%.bib$", "")))
  end
end

-- texlab watches the project directory, which only sees the symlink and not
-- writes to its target, so tell it when Better BibTeX rewrites the library.
local function notify_texlab()
  local changes = {}
  for path in pairs(linked) do
    table.insert(changes, { uri = vim.uri_from_fname(path), type = 2 })
  end
  if #changes == 0 then
    return
  end
  for _, client in ipairs(vim.lsp.get_clients({ name = "texlab" })) do
    client:notify("workspace/didChangeWatchedFiles", { changes = changes })
  end
end

local function watch_library()
  local dir = vim.fs.dirname(M.library)
  if watcher or not vim.uv.fs_stat(dir) then
    return
  end

  watcher = vim.uv.new_fs_event()
  local timer = vim.uv.new_timer()
  watcher:start(dir, {}, function(err, filename)
    if err or filename ~= vim.fs.basename(M.library) then
      return
    end
    timer:stop()
    timer:start(500, 0, vim.schedule_wrap(notify_texlab))
  end)
end

function M.attach(buf)
  M.link(buf)
  watch_library()

  local function map(mode, lhs, rhs, desc)
    vim.keymap.set(mode, lhs, rhs, { buffer = buf, desc = desc })
  end

  map("n", "<leader>zc", M.pick, "Insert citation from Zotero")
  map("i", "<C-z>", M.pick, "Insert citation from Zotero")
  map("n", "<leader>zo", M.open_under_cursor, "Open PDF of citation under cursor in Zotero")
  map("n", "<leader>zl", function()
    M.link(buf, true)
  end, "Link Zotero library into this project")
end

return M

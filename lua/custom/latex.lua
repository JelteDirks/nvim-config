vim.notify("lua/custom/latex.lua", vim.log.levels.INFO)

-- Builds LaTeX documents with latexmk and shows them in Skim, in place of
-- texlab's build and forward search. A project is the nearest directory with a
-- latexmkrc, which sets the engine, flags and output directory, so this module,
-- make and a plain `latexmk` in a terminal all build the same way. Without a
-- latexmkrc the project is the git repository and pdfLaTeX is used.
--
-- A document is a .tex file with a \documentclass. Saving a document builds it;
-- saving any other file builds the project's target, picked with <leader>lt and
-- kept for this Neovim instance only (asked for when there is more than one).

local M = {}

M.displayline = "/Applications/Skim.app/Contents/SharedSupport/displayline"
-- Flags for projects without a latexmkrc; a latexmkrc sets its own.
M.default_args = { "-pdf", "-interaction=nonstopmode", "-file-line-error", "-synctex=1" }

local targets = {} -- project root -> chosen document
local outputs = {} -- document -> { pdf, log, cwd }
local running = {} -- document -> { again = bool }

local function project(buf)
  local root = vim.fs.root(buf, { "latexmkrc", ".latexmkrc" })
  if root then
    return root, true
  end
  local file = vim.api.nvim_buf_get_name(buf)
  return vim.fs.root(buf, ".git") or vim.fs.dirname(file), false
end

local function is_document(path)
  local ok, lines = pcall(vim.fn.readfile, path, "", 50)
  if not ok then
    return false
  end
  for _, line in ipairs(lines) do
    if line:match("^%s*\\documentclass") then
      return true
    end
  end
  return false
end

local function documents(root)
  local found = {}
  local skip = { [".git"] = true, build = true, node_modules = true }
  for name, kind in vim.fs.dir(root, {
    depth = 4,
    skip = function(dir)
      return not skip[vim.fs.basename(dir)]
    end,
  }) do
    if kind == "file" and name:match("%.tex$") and is_document(root .. "/" .. name) then
      table.insert(found, root .. "/" .. name)
    end
  end
  table.sort(found)
  return found
end

local function relative(root, path)
  return path:sub(#root + 2)
end

-- Where latexmk puts the PDF and log, which the latexmkrc may have moved.
local function locate(doc, root)
  if outputs[doc] then
    return outputs[doc]
  end
  local cmd = { "latexmk", "-cd", "-dir-report-only", relative(root, doc) }
  local result = vim.system(cmd, { cwd = root, text = true }):wait()
  local report = (result.stdout or "") .. (result.stderr or "")
  local cwd = report:match("Latexmk: Cwd: '([^\n]*)'") or vim.fs.dirname(doc)
  local aux, out = report:match("out2 dir:%s*'([^']*)', '([^']*)'")
  local base = report:match("Base name of generated files:%s*'([^']*)'")
    or vim.fn.fnamemodify(doc, ":t:r")
  local function dir(d)
    return (d == nil or d == "." or d == "") and cwd or cwd .. "/" .. d:gsub("/$", "")
  end
  outputs[doc] = {
    cwd = cwd,
    pdf = dir(out) .. "/" .. base .. ".pdf",
    log = dir(aux) .. "/" .. base .. ".log",
  }
  return outputs[doc]
end

local function pick(root, on_choice)
  local docs = documents(root)
  if #docs == 0 then
    vim.notify("No LaTeX document (with \\documentclass) in " .. root, vim.log.levels.WARN)
    return
  end
  -- Deferred so the picker can take focus when called from an autocmd
  -- (build on save), where nested autocmds such as Telescope's don't fire.
  vim.schedule(function()
    vim.ui.select(docs, {
      prompt = "LaTeX document to build",
      format_item = function(doc)
        return relative(root, doc) .. (targets[root] == doc and "  (current)" or "")
      end,
    }, function(doc)
      if doc then
        targets[root] = doc
        vim.notify("LaTeX target: " .. relative(root, doc))
        if on_choice then
          on_choice(doc)
        end
      end
    end)
  end)
end

-- Calls on_doc with the document to build for buf, asking first if needed.
local function with_document(buf, on_doc)
  local root, has_rc = project(buf)
  local file = vim.api.nvim_buf_get_name(buf)
  if is_document(file) then
    return on_doc(file, root, has_rc)
  end
  if targets[root] and vim.uv.fs_stat(targets[root]) then
    return on_doc(targets[root], root, has_rc)
  end
  local docs = documents(root)
  if #docs == 1 then
    targets[root] = docs[1]
    return on_doc(docs[1], root, has_rc)
  end
  pick(root, function(doc)
    on_doc(doc, root, has_rc)
  end)
end

-- Errors from a -file-line-error log, as quickfix items.
local function log_errors(out)
  local ok, lines = pcall(vim.fn.readfile, out.log)
  if not ok then
    return {}
  end
  local items = {}
  for _, line in ipairs(lines) do
    local file, lnum, text = line:match("^(.-%.%a+):(%d+): (.+)$")
    if file then
      if not file:match("^/") then
        file = vim.fs.normalize(out.cwd .. "/" .. file:gsub("^%./", ""))
      end
      table.insert(items, { filename = file, lnum = tonumber(lnum), text = text, type = "E" })
    end
  end
  return items
end

local function forward_search(doc, root, win)
  local out = locate(doc, root)
  if not vim.uv.fs_stat(out.pdf) then
    vim.notify("No PDF yet, build first: " .. out.pdf, vim.log.levels.WARN)
    return
  end
  local buf = vim.api.nvim_win_get_buf(win)
  local line = vim.api.nvim_win_get_cursor(win)[1]
  vim.system({ M.displayline, "-r", "-g", tostring(line), out.pdf, vim.api.nvim_buf_get_name(buf) })
end

local function build(doc, root, has_rc, on_success)
  if running[doc] then
    running[doc].again = true
    return
  end
  running[doc] = { again = false }

  local cmd = { "latexmk", "-cd" }
  if not has_rc then
    vim.list_extend(cmd, M.default_args)
  end
  table.insert(cmd, relative(root, doc))

  vim.system(cmd, { cwd = root, text = true }, vim.schedule_wrap(function(result)
    local again = running[doc].again
    running[doc] = nil
    if again then
      return build(doc, root, has_rc, on_success)
    end

    local name = vim.fs.basename(doc)
    local errors = log_errors(locate(doc, root))
    vim.fn.setqflist({}, " ", { title = "LaTeX: " .. name, items = errors })
    if result.code ~= 0 then
      local first = errors[1] and (": " .. errors[1].text) or ", see " .. locate(doc, root).log
      vim.notify("LaTeX build of " .. name .. " failed" .. first .. " (:copen for all)", vim.log.levels.ERROR)
    elseif on_success then
      on_success()
    end
  end))
end

function M.build()
  with_document(vim.api.nvim_get_current_buf(), function(doc, root, has_rc)
    build(doc, root, has_rc, function()
      vim.notify("Built " .. vim.fs.basename(doc))
    end)
  end)
end

function M.forward()
  local win = vim.api.nvim_get_current_win()
  with_document(vim.api.nvim_get_current_buf(), function(doc, root, has_rc)
    forward_search(doc, root, win)
  end)
end

-- Pick the target, then build it so its PDF is current.
function M.pick()
  local root, has_rc = project(vim.api.nvim_get_current_buf())
  pick(root, function(doc)
    build(doc, root, has_rc)
  end)
end

function M.attach(buf)
  local function map(lhs, rhs, desc)
    vim.keymap.set("n", lhs, rhs, { buffer = buf, desc = desc })
  end

  map("<leader>lb", M.build, "Build LaTeX document")
  map("<leader>lv", M.forward, "Forward search to PDF in Skim")
  map("<leader>lt", M.pick, "Pick LaTeX document to build")
  map("<leader>lB", function()
    vim.g.latex_autobuild = not (vim.g.latex_autobuild ~= false)
    vim.notify("LaTeX build on save: " .. (vim.g.latex_autobuild and "on" or "off"))
  end, "Toggle LaTeX build on save")

  -- Build on save, then show the saved position in Skim.
  local group = vim.api.nvim_create_augroup("latex-build-on-save", { clear = false })
  vim.api.nvim_clear_autocmds({ group = group, buffer = buf })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    buffer = buf,
    callback = function()
      if vim.g.latex_autobuild == false then
        return
      end
      local win = vim.api.nvim_get_current_win()
      with_document(buf, function(doc, root, has_rc)
        build(doc, root, has_rc, function()
          if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf then
            forward_search(doc, root, win)
          end
        end)
      end)
    end,
  })
end

return M

vim.notify("lua/plugins/lsp.lua", vim.log.levels.INFO)

return {
  {
    "neovim/nvim-lspconfig",
    event = { "BufReadPre", "BufNewFile" },
    dependencies = {
      {
        "folke/lazydev.nvim",
        ft = "lua",
        opts = {
          library = {
            "nvim-dap-ui",
            { path = "${3rd}/luv/library", words = { "vim%.uv" } },
          },
        },
      },
      "saghen/blink.cmp",
    },
    config = function()
      local capabilities = require('blink.cmp').get_lsp_capabilities()

      vim.lsp.config("*", {
        capabilities = capabilities,
      })

      vim.lsp.config("ts_ls", {
        cmd = { "npx", "typescript-language-server", "--stdio" },
        filetypes = { "javascript", "javascriptreact", "typescript", "typescriptreact" },
        root_markers = { "package.json", "tsconfig.json", "jsconfig.json", ".git" },
      })

      vim.lsp.config("html", {
        cmd = { "npx", "vscode-html-language-server", "--stdio" },
        filetypes = { "html" },
        root_markers = { "package.json", ".git" },
      })

      vim.lsp.config("cssls", {
        cmd = { "npx", "vscode-css-language-server", "--stdio" },
        filetypes = { "css", "scss", "less" },
        root_markers = { "package.json", ".git" },
      })

      vim.lsp.config("jsonls", {
        cmd = { "npx", "vscode-json-language-server", "--stdio" },
        filetypes = { "json", "jsonc" },
        root_markers = { "package.json", ".git" },
      })

      vim.lsp.config("texlab", {
        settings = {
          texlab = {
            build = {
              executable = "latexmk",
              args = {
                "-pdf",
                "-interaction=nonstopmode",
                "-synctex=1",
                "%f",
              },
              -- Builds on save are sent from the LspAttach autocmd below, so the
              -- request carries the cursor position for forwardSearchAfter.
              onSave = false,
              forwardSearchAfter = true,
            },
            forwardSearch = {
              executable = "/Applications/Skim.app/Contents/SharedSupport/displayline",
              args = { "-r", "-g", "%l", "%p", "%f" },
            },
            chktex = {
              onOpenAndSave = true,
              onEdit = false,
            },
          },
        },
      })

      -- Grammar/style/spell checking, LaTeX only. Install with `brew install ltex-ls-plus`.
      vim.lsp.config("ltex_plus", {
        cmd = { "ltex-ls-plus" },
        filetypes = { "tex" },
        root_markers = { ".git", ".latexmkrc", "latexmkrc" },
        settings = {
          ltex = {
            language = "en-GB",
            checkFrequency = "save",
          },
        },
      })

      -- Swift, through the selected Xcode's sourcekit-lsp so that it matches the
      -- compiler. SwiftPM packages work as they are. An Xcode project needs a
      -- buildServer.json next to it, written by xcode-build-server:
      --   xcode-build-server config -project Breaker.xcodeproj -scheme Breaker
      -- and one build (Xcode or xcodebuild) that it can read the flags from.
      vim.lsp.config("sourcekit", {
        cmd = { "xcrun", "sourcekit-lsp" },
        -- lspconfig also lists c, cpp, objc and objcpp, which clangd handles.
        filetypes = { "swift" },
        -- The nearest buildServer.json or Package.swift wins, so a local package
        -- next to an Xcode project gets its own SwiftPM workspace. lspconfig's
        -- default prefers any *.xcodeproj further up.
        root_dir = function(bufnr, on_dir)
          local file = vim.api.nvim_buf_get_name(bufnr)
          local marker = vim.fs.find({ "buildServer.json", ".bsp", "Package.swift" }, {
            upward = true,
            path = vim.fs.dirname(file),
          })[1]
          on_dir(marker and vim.fs.dirname(marker) or vim.fs.root(bufnr, ".git") or vim.fs.dirname(file))
        end,
      })

      vim.lsp.config('jdtls', {
        cmd = { 'jdtls' }
      })

      vim.lsp.enable('jdtls')

      vim.lsp.config("clangd", {
        cmd = {
          "clangd",
          "--background-index",
          "--clang-tidy",
          "--header-insertion=iwyu",
          "--completion-style=detailed",
          "--function-arg-placeholders",
          "--fallback-style=llvm",
        },
        root_markers = {
          ".clangd",
          ".clang-tidy",
          ".clang-format",
          "compile_commands.json",
          "compile_flags.txt",
          "build/compile_commands.json",
          "build/debug/compile_commands.json",
          "build/release/compile_commands.json",
          ".git",
        },
      })

      vim.lsp.enable({
        "clangd",
        --"basedpyright",
        "anakin_language_server",
        "ts_ls",
        "html",
        "cssls",
        "jsonls",
        "lua_ls",
        "texlab",
        "ltex_plus",
        "sourcekit",
      })

      vim.api.nvim_create_autocmd("LspAttach", {
        group = vim.api.nvim_create_augroup("LspKeymaps", { clear = true }),
        callback = function(attach_event)
          local function nmap(lhs, rhs, opts)
            opts = opts or {}
            opts.buffer = attach_event.buf
            vim.keymap.set("n", lhs, rhs, opts)
          end

          local function vmap(lhs, rhs, opts)
            opts = opts or {}
            opts.buffer = attach_event.buf
            vim.keymap.set("v", lhs, rhs, opts)
          end

          nmap("gd", vim.lsp.buf.definition, { desc = "Go to definition (lsp)" })
          nmap("gD", vim.lsp.buf.declaration, { desc = "Go to declaration (lsp)" })
          nmap("gt", vim.lsp.buf.type_definition, { desc = "Go to type definition (lsp)" })
          nmap("gi", vim.lsp.buf.implementation, { desc = "Go to implementation (lsp)" })

          local client = vim.lsp.get_client_by_id(attach_event.data.client_id)
          local lsp_attach_group = "lsp-attach-highlights"

          if client and client.name == "clangd" then
            nmap("<leader>ch", "<cmd>LspClangdSwitchSourceHeader<cr>", { desc = "Switch source/header (clangd)" })
          end

          if client and client.name == "texlab" then
            nmap("<leader>lb", "<cmd>LspTexlabBuild<cr>", { desc = "Build LaTeX" })
            nmap("<leader>lv", "<cmd>LspTexlabForward<cr>", { desc = "Forward search to PDF" })

            local build_group = vim.api.nvim_create_augroup("texlab-build-on-save", { clear = false })
            vim.api.nvim_clear_autocmds({ group = build_group, buffer = attach_event.buf })
            vim.api.nvim_create_autocmd("BufWritePost", {
              group = build_group,
              buffer = attach_event.buf,
              callback = function()
                local params = { textDocument = vim.lsp.util.make_text_document_params(attach_event.buf) }
                if vim.api.nvim_get_current_buf() == attach_event.buf then
                  params = vim.lsp.util.make_position_params(0, client.offset_encoding)
                end
                client:request("textDocument/build", params, function(err, result)
                  if err then
                    vim.notify("LaTeX build failed: " .. err.message, vim.log.levels.ERROR)
                  elseif result and result.status == 1 then
                    vim.notify("LaTeX build finished with errors", vim.log.levels.WARN)
                  elseif result and result.status == 2 then
                    vim.notify("LaTeX build could not be started", vim.log.levels.ERROR)
                  end
                end, attach_event.buf)
              end,
            })
          end

          if client and client:supports_method(vim.lsp.protocol.Methods.textDocument_formatting, attach_event.buf) then
            nmap("grf", vim.lsp.buf.format, { desc = "Format document" })
            vmap("grf", vim.lsp.buf.format, { desc = "Format selection" })
          end

          if client and client:supports_method(vim.lsp.protocol.Methods.textDocument_documentHighlight, attach_event.buf) then
            local highlight_augroup = vim.api.nvim_create_augroup(lsp_attach_group, { clear = false })
            vim.api.nvim_create_autocmd({ 'CursorHold', 'CursorHoldI' }, {
              buffer = attach_event.buf,
              group = highlight_augroup,
              callback = vim.lsp.buf.document_highlight,
            })

            vim.api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI' }, {
              buffer = attach_event.buf,
              group = highlight_augroup,
              callback = vim.lsp.buf.clear_references,
            })

            vim.api.nvim_create_autocmd('LspDetach', {
              group = vim.api.nvim_create_augroup("lsp-detach-highlight", { clear = true }),
              callback = function(detach_event)
                vim.lsp.buf.clear_references()
                vim.api.nvim_clear_autocmds { group = lsp_attach_group, buffer = detach_event.buf }
              end,
            })
          end
        end,
      })


      vim.keymap.set("n", "<leader>FS", function()
        require("telescope.builtin").lsp_document_symbols()
      end, { desc = "Find document symbols" })

      vim.keymap.set("n", "<leader>fs", function()
        require("telescope.builtin").lsp_workspace_symbols()
      end, { desc = "Find workspace symbols" })
    end,
  }
}

vim.notify("lua/plugins/treesitter.lua", vim.log.levels.INFO)

return {
  {
    "nvim-treesitter/nvim-treesitter",
    branch = 'master',
    lazy = false,
    build = ":TSUpdate",
    opts = {
      ensure_installed = {
        "c",
        "cpp",
        "cmake",
        "rust",
        "lua",
        "vim",
        "vimdoc",
        "query",
        "markdown",
        "markdown_inline",
        "git_rebase",
        "gitcommit",
        "git_config",
        "gitattributes",
        "diff",
        "gitignore",
        "html",
        "css",
        "javascript",
        "python",
        "latex",
        "bibtex",
        "swift", -- generated from its grammar: needs the tree-sitter CLI and node
      },
      auto_install = true,
      indent = {
        enable = true,
        disable = { "python", "yaml" }
      },
      highlight = {
        enable = true,
        disable = function(lang, buf)
          local max_filesize = 100 * 1024 -- 100 KB
          local ok, stats = pcall(vim.loop.fs_stat, vim.api.nvim_buf_get_name(buf))
          if ok and stats and stats.size > max_filesize then
            return true
          end
        end,
        additional_vim_regex_highlighting = false,
      },
    },
    config = function(_, opts)
      -- This (archived) branch runs `tree-sitter generate --no-bindings`, a flag
      -- that tree-sitter 0.25+ removed. Parsers generated from their grammar,
      -- such as swift, fail to install without this override.
      require('nvim-treesitter.install').ts_generate_args = { "generate", "--abi", vim.treesitter.language_version }

      require('nvim-treesitter.configs').setup(opts)

      -- Metal Shading Language is C++ with extra attributes; the C++ parser
      -- highlights it well enough, and clangd stays out of .metal files.
      vim.treesitter.language.register("cpp", "metal")

      -- Explicitly ensure highlighting starts for markdown
      vim.api.nvim_create_autocmd("FileType", {
        pattern = { "markdown" },
        callback = function()
          vim.treesitter.start()
        end,
      })
    end,
  }
}

vim.notify("lua/plugins/blink-cmp.lua", vim.log.levels.INFO)

return {
  {
    'saghen/blink.cmp',
    event = 'VimEnter',
    version = '1.*',

    dependencies = {
      {
        'L3MON4D3/LuaSnip',
        version = '2.*',
        build = (function()
          if vim.fn.has 'win32' == 1 or vim.fn.executable 'make' == 0 then
            return
          end
          return 'make install_jsregexp'
        end)(),
        dependencies = { 'rafamadriz/friendly-snippets' },
        opts = {},
        config = function(_, opts)
          require('luasnip').setup(opts)
          require('luasnip.loaders.from_vscode').lazy_load()
        end,
      },
      'folke/lazydev.nvim',
    },

    --- @module 'blink.cmp'
    --- @type blink.cmp.Config
    opts = {
      keymap = {
        preset = 'default',
      },

      appearance = {
        nerd_font_variant = 'mono',
      },

      completion = {
        documentation = { auto_show = true },
        trigger = {
          show_on_insert_on_trigger_character = true,
          show_on_keyword = true,
          show_on_trigger_character = true,
          show_on_accept_on_trigger_character = true,
          show_on_x_blocked_trigger_characters = {},
        },
      },


      sources = {
        default = { 'lsp', 'path', 'snippets', 'lazydev' },
        providers = {
          lazydev = { module = 'lazydev.integrations.blink', score_offset = 100 },
          lsp = {
            -- texlab gives labels of figures and tables the kind Method, so
            -- auto_brackets appended `{}` to them (`\autoref{fig:x{}}`). In TeX
            -- buffers, show those as Reference instead; commands stay Function
            -- and keep their `{}`.
            transform_items = function(ctx, items)
              if vim.bo[ctx.bufnr].filetype ~= 'tex' then
                return items
              end
              local kinds = require('blink.cmp.types').CompletionItemKind
              for _, item in ipairs(items) do
                if item.kind == kinds.Method then
                  item.kind = kinds.Reference
                end
              end
              return items
            end,
          },
        },
      },

      enabled = function()
        return vim.g.completion
      end,

      snippets = { preset = 'luasnip' },
      -- See :h blink-cmp-config-fuzzy for more information
      fuzzy = { implementation = 'rust' },

      signature = { enabled = true },
    },
  },
}

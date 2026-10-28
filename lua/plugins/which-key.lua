vim.g.which_key_enabled = true

return {
  "folke/which-key.nvim",
  event = "VeryLazy",
  opts = {
    enabled = vim.g.which_key_enabled,
  },
  keys = {
    {
      "<leader>?",
      function()
        require("which-key").show({ global = false })
      end,
      desc = "Buffer Local Keymaps (which-key)",
    },
  },
}

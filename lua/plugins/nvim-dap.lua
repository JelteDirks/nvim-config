return {
  {
    'mfussenegger/nvim-dap',
    dependencies = {
      'rcarriga/nvim-dap-ui',
      'mfussenegger/nvim-dap-python',
      'nvim-neotest/nvim-nio',
      {
        'theHamsta/nvim-dap-virtual-text',
        dependencies = {
          'nvim-treesitter/nvim-treesitter',
        },
        opts = {
        },
      }
    },
    keys = {
      {
        '<leader>dc',
        function()
          local dap = require("dap")
          local cmake_dap = require("custom.cmake_dap")
          local ft = vim.bo.filetype
          if not dap.session() and (ft == "c" or ft == "cpp") and cmake_dap.available() then
            cmake_dap.pick()
          else
            dap.continue()
          end
        end,
        desc = 'Continue / start CMake target (DAP)',
      },
      {
        '<leader>dd',
        function()
          require("custom.cmake_dap").pick()
        end,
        desc = 'Debug CMake target (DAP)',
      },
      {
        '<leader>du',
        function()
          require("dap").step_out()
        end,
        desc = 'Step out (DAP)',
      },
      {
        '<leader>dn',
        function()
          require("dap").step_over()
        end,
        desc = 'Step over (DAP)',
      },
      {
        '<leader>ds',
        function()
          require("dap").step_into()
        end,
        desc = 'Step into (DAP)',
      },
      {
        '<leader>db',
        function()
          require("dap").toggle_breakpoint()
        end,
        desc = 'Toggle breakpoint (DAP)',
      },
      {
        '<leader>dh',
        function()
          require('dap').run_to_cursor()
        end,
        desc = 'Run to cursor (DAP)',
      },
      {
        '<leader>dui',
        function()
          require('dapui').toggle()
        end,
        desc = 'Toggle dap ui (DAP)',
      },
      {
        '<leader>drc',
        function()
          require("dap").repl.close()
        end,
        desc = 'Close debug repl (DAP)',
      },
      {
        '<leader>dro',
        function()
          require("dap").repl.open()
        end,
        desc = 'Open debug repl (DAP)',
      },
      {
        '<leader>dl',
        function()
          require("dap").set_breakpoint(nil, nil, vim.fn.input("Breakpoint log message: "))
        end,
        desc = 'Set log point at cursor (DAP)',
      },
      {
        '<leader>dt',
        function()
          require("dap").terminate()
        end,
        desc = 'Terminate current session (DAP)',
      },
      {
        '<leader>df',
        function()
          require("dap").focus_frame()
        end,
        desc = 'Focus on the current frame (DAP)',
      },
    },
    config = function()
      local dapui = require("dapui")
      local dap = require("dap")

      dap.listeners.after.event_initialized['dapui_config'] = dapui.open

      dapui.setup()

      local codelldbext = vim.fn.expand("~/bin/codelldb/")
      local codelldbadapter = codelldbext .. "extension/adapter/codelldb"
      local stat = vim.uv.fs_stat(codelldbadapter)

      if not stat or stat.type ~= "file" then
        vim.notify("can not find codelldb", vim.log.levels.ERROR)
      end

      dap.adapters.codelldb = {
        type = "executable",
        command = codelldbadapter,
      }

      dap.configurations.cpp = {
        {
          name = "Launch file",
          type = "codelldb",
          request = "launch",
          program = function()
            return vim.fn.input('Path to executable: ', vim.fn.getcwd() .. '/', 'file')
          end,
          cwd = '${workspaceFolder}',
          stopOnEntry = false,
        },
      }

      dap.configurations.c = dap.configurations.cpp

      -- DAP setup for javascript (browser via chrome + node) using vscode-js-debug
      local js_debug_server = vim.fn.expand("~/bin/js-debug/src/dapDebugServer.js")

      if not vim.uv.fs_stat(js_debug_server) then
        vim.notify("can not find js-debug (dapDebugServer.js)", vim.log.levels.ERROR)
      end

      for _, adapter in ipairs({ "pwa-chrome", "pwa-node" }) do
        dap.adapters[adapter] = {
          type = "server",
          host = "localhost",
          port = "${port}",
          executable = {
            command = "node",
            args = { js_debug_server, "${port}" },
          },
        }
      end

      dap.configurations.javascript = {
        {
          name = "Launch Chrome (polis harness)",
          type = "pwa-chrome",
          request = "launch",
          url = function()
            return vim.fn.input("URL: ", "http://localhost:8000/harness/index.html")
          end,
          webRoot = "${workspaceFolder}",
          sourceMaps = true,
        },
        {
          name = "Launch current file (node)",
          type = "pwa-node",
          request = "launch",
          program = "${file}",
          cwd = "${workspaceFolder}",
        },
      }

      -- DAP setup for python
      local dap = require("dap")
      local dap_python = require("dap-python")

      dap_python.setup("uv")

      table.insert(dap.configurations.python, {
        type = "python",
        request = "launch",
        name = "file:args:workingdirectory",

        program = function()
          return vim.fn.input(
            "Python file: ",
            vim.fn.getcwd() .. "/",
            "file"
          )
        end,

        args = function()
          local input = vim.fn.input("Arguments: ")
          return vim.split(input, "%s+", { trimempty = true })
        end,

        cwd = function()
          return vim.fn.input(
            "Working directory: ",
            vim.fn.getcwd(),
            "dir"
          )
        end,

        console = "integratedTerminal",
      })

    end
  }
}

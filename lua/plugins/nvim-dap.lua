return {
  {
    'mfussenegger/nvim-dap',
    dependencies = {
      'rcarriga/nvim-dap-ui',
      'nvim-neotest/nvim-nio',
      {
        'theHamsta/nvim-dap-virtual-text',
        dependencies = { 'nvim-treesitter/nvim-treesitter' },
        opts = {},
      },
    },
    keys = {
      { '<leader>dc', function() require('dap').continue() end,          desc = 'Continue (DAP)' },
      { '<leader>du', function() require('dap').step_out() end,          desc = 'Step out (DAP)' },
      { '<leader>dn', function() require('dap').step_over() end,         desc = 'Step over (DAP)' },
      { '<leader>ds', function() require('dap').step_into() end,         desc = 'Step into (DAP)' },
      { '<leader>db', function() require('dap').toggle_breakpoint() end, desc = 'Toggle breakpoint (DAP)' },
      { '<leader>dh', function() require('dap').run_to_cursor() end,     desc = 'Run to cursor (DAP)' },
      { '<leader>dui', function() require('dapui').toggle() end,         desc = 'Toggle dap ui (DAP)' },
      { '<leader>drc', function() require('dap').repl.close() end,       desc = 'Close debug repl (DAP)' },
      { '<leader>dro', function() require('dap').repl.open() end,        desc = 'Open debug repl (DAP)' },
      {
        '<leader>dl',
        function()
          require('dap').set_breakpoint(nil, nil, vim.fn.input('Breakpoint log message: '))
        end,
        desc = 'Set log point at cursor (DAP)',
      },
      { '<leader>dt', function() require('dap').terminate() end,         desc = 'Terminate current session (DAP)' },
      { '<leader>df', function() require('dap').focus_frame() end,       desc = 'Focus on the current frame (DAP)' },
      -- Sniper workflow: pick a launch script, run it, auto-attach
      { '<leader>dS', function() require('sniper_debug').run() end,      desc = 'Run sniper script + attach (DAP)' },
    },
    config = function()
      local dap = require('dap')
      local dapui = require('dapui')
      dapui.setup()

      -- ================= paths =================
      local SCRIPTS_DIR    = '/home/s148615/shellscripts'
      local SNIPER_BINARY  = vim.fn.expand('$HOME/sniper-vr/lib/sniper')
      local SNIPER_PROCESS = 'sniper' -- verify with: pgrep -a sniper (while a sim runs)

      -- ================= adapter: codelldb =================
      local codelldb_bin = vim.fn.expand('~/bin/codelldb/extension/adapter/codelldb')
      if vim.uv.fs_stat(codelldb_bin) == nil then
        vim.notify(
          'codelldb not found at ' .. codelldb_bin ..
          '\nInstall it (see github.com/vadimcn/codelldb/releases), then restart.',
          vim.log.levels.ERROR
        )
      end
      dap.adapters.codelldb = {
        type = 'server',
        port = '${port}',
        executable = {
          command = codelldb_bin,
          args = { '--port', '${port}' },
        },
      }

      -- ================= helpers =================
      -- Poll until a process with this exact name exists, return its PID
      local function wait_for_process(name, timeout_ms)
        return function()
          timeout_ms = timeout_ms or 60000
          local deadline = vim.uv.now() + timeout_ms
          vim.notify('Waiting for process "' .. name .. '"...', vim.log.levels.INFO)
          while vim.uv.now() < deadline do
            local out = vim.fn.systemlist({ 'pgrep', '-u', vim.fn.getenv('USER'), '-nx', name })
            if vim.v.shell_error == 0 and out[1] then
              return tonumber(out[1])
            end
            vim.wait(50)
          end
          error('Timed out waiting for process: ' .. name)
        end
      end

      -- ================= configurations =================
      dap.configurations.cpp = {
        {
          name = 'Attach to Sniper (wait for launch)',
          type = 'codelldb',
          request = 'attach',
          program = SNIPER_BINARY,
          pid = wait_for_process(SNIPER_PROCESS),
        },
        {
          name = 'Attach to running process (pick)',
          type = 'codelldb',
          request = 'attach',
          pid = require('dap.utils').pick_process,
        },
        {
          name = 'Launch executable',
          type = 'codelldb',
          request = 'launch',
          program = function()
            return vim.fn.input('Path to executable: ', vim.fn.getcwd() .. '/', 'file')
          end,
          cwd = '${workspaceFolder}',
          stopOnEntry = false,
        },
      }
      dap.configurations.c = dap.configurations.cpp

      -- ================= sniper script runner =================
      local M = {}
      function M.run()
        local scripts = vim.fn.globpath(SCRIPTS_DIR, '*.sh', false, true)
        if #scripts == 0 then
          vim.notify('No scripts found in ' .. SCRIPTS_DIR, vim.log.levels.ERROR)
          return
        end
        vim.ui.select(scripts, {
          prompt = 'Sniper launch script:',
          format_item = function(item) return vim.fn.fnamemodify(item, ':t') end,
        }, function(choice)
          if not choice then return end
          local bench = vim.fn.input('Benchmark (empty = all): ')
          local cmd = { 'bash', choice }
          if bench ~= '' then table.insert(cmd, bench) end
          -- run the script in a bottom terminal split
          vim.cmd('botright 15new')
          vim.fn.termopen(cmd)
          vim.cmd('wincmd p')
          -- attach as soon as the sniper process appears
          dap.run({
            name = 'Attach to Sniper',
            type = 'codelldb',
            request = 'attach',
            --program = SNIPER_BINARY,
            pid = wait_for_process(SNIPER_PROCESS),
          })
        end)
      end
      package.loaded['sniper_debug'] = M

      -- Remember the window/buffer where debugging started
      local debug_start_win = nil
      local debug_start_buf = nil

      local function remember_current_place()
        debug_start_win = vim.api.nvim_get_current_win()
        debug_start_buf = vim.api.nvim_get_current_buf()
      end

      local function restore_current_place()
        vim.schedule(function()
          if debug_start_win and vim.api.nvim_win_is_valid(debug_start_win) then
            vim.api.nvim_set_current_win(debug_start_win)

            if debug_start_buf and vim.api.nvim_buf_is_valid(debug_start_buf) then
              vim.api.nvim_win_set_buf(debug_start_win, debug_start_buf)
            end
          end
        end)
      end

      -- Before starting/attaching, remember where you were
      dap.listeners.before.attach['stay_in_original_file'] = remember_current_place
      dap.listeners.before.launch['stay_in_original_file'] = remember_current_place

      -- When debugger stops on a frame, restore your original file/window
      dap.listeners.after.event_stopped['stay_in_original_file'] = restore_current_place
      dap.listeners.after.stackTrace['stay_in_original_file'] = restore_current_place

      -- ================= dap-ui auto open/close =================
      dap.listeners.after.event_initialized['dapui_config'] = dapui.open
      dap.listeners.after.event_exited['dapui_config'] = dapui.close
    end,
  },
}

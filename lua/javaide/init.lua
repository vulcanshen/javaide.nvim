local M = {}

local function setup_debugger()
  local dap, dapui = require("dap"), require("dapui")
  require("javaide.run").setup_adapter()
  -- One panel at the bottom. It opens with the first session and stays, so the layout does not jump.
  dapui.setup({
    layouts = {
      {
        position = "bottom",
        size = 12,
        elements = {
          { id = "stacks", size = 0.25 },
          { id = "scopes", size = 0.4 },
          { id = "repl", size = 0.35 },
        },
      },
    },
  })
  dap.listeners.before.launch.javaide = function()
    dapui.open()
  end
end

--- nvim-dap and its UI are only loaded when they are first needed.
local function dap(action, ...)
  local args = { ... }
  return function()
    require("dap")[action](unpack(args))
  end
end

function M.setup()
  local run = require("javaide.run")

  for name, sign in pairs({
    DapBreakpoint = { text = "●", texthl = "DiagnosticError" },
    DapBreakpointRejected = { text = "○", texthl = "DiagnosticError" },
    DapStopped = { text = "▶", texthl = "DiagnosticWarn", linehl = "Visual" },
  }) do
    vim.fn.sign_define(name, sign)
  end

  local ready = false
  local function debugger(fn)
    return function()
      if not ready then
        ready = true
        setup_debugger()
      end
      fn()
    end
  end

  local debug = debugger(run.debug)
  -- Function keys as in IntelliJ IDEA. Inside tmux, Shift+F8 arrives as F20, Ctrl+F8 as F32 and so on.
  -- stylua: ignore
  local keys = {
    { { "<S-F10>", "<F22>", "<leader>rr" }, run.run, "Run" },
    { { "<S-F9>", "<F21>", "<leader>rd" }, debug, "Debug" },
    { { "<C-F2>", "<F26>", "<leader>rs" }, run.stop, "Stop" },
    { { "<leader>rc" }, run.choose, "Choose Run Configuration" },
    { { "<leader>rt" }, run.run_test, "Run Test at Cursor" },
    { { "<leader>rT" }, debugger(run.debug_test), "Debug Test at Cursor" },
    { { "<leader>rm" }, run.run_task, "Run Maven / Gradle Task" },
    { { "<C-F8>", "<F32>", "<leader>rb" }, debugger(dap("toggle_breakpoint")), "Toggle Breakpoint" },
    { { "<F7>" }, debugger(dap("step_into")), "Step Into" },
    { { "<F8>" }, debugger(dap("step_over")), "Step Over" },
    { { "<S-F8>", "<F20>" }, debugger(dap("step_out")), "Step Out" },
    { { "<F9>" }, debugger(function()
      if require("dap").session() then require("dap").continue() else run.debug() end
    end), "Resume / Debug" },
    { { "<M-5>", "<leader>ru" }, debugger(function() require("dapui").toggle() end), "Debug Panel" },
  }
  for _, key in ipairs(keys) do
    for _, lhs in ipairs(key[1]) do
      vim.keymap.set("n", lhs, key[2], { desc = key[3] })
    end
  end

  local group = vim.api.nvim_create_augroup("javaide", {})
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = "java",
    callback = function(event)
      require("javaide.server").attach(event.buf)
    end,
  })
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = "dap-repl",
    callback = function(event)
      vim.b[event.buf].completion = false -- blink.cmp would take <CR> from the prompt
    end,
  })
end

return M

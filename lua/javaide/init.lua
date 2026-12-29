local M = {}

--- Four spaces as usual in Java, unless the file or an .editorconfig says otherwise.
local function set_indent(buf)
  if (vim.b[buf].editorconfig or {}).indent_size then
    return
  end
  local width = 4
  for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, 200, false)) do
    local indent = line:match("^(%s+)[%w@}]") -- not the lines of a comment
    if indent then
      width = indent:find("\t") and 0 or #indent
      break
    end
  end
  vim.bo[buf].expandtab = width > 0
  vim.bo[buf].tabstop = width > 0 and width or 4
  vim.bo[buf].shiftwidth = width
end

--- nvim-dap and its UI are only loaded when they are first needed.
local function dap(action, ...)
  local args = { ... }
  return function()
    require("dap")[action](unpack(args))
  end
end

local function evaluate()
  vim.ui.input({ prompt = "Evaluate" }, function(expression)
    if expression and expression ~= "" then
      require("dapui").eval(expression, { enter = true })
    end
  end)
end

local function set_condition()
  local buf, line = vim.api.nvim_get_current_buf(), vim.api.nvim_win_get_cursor(0)[1]
  local current
  for _, breakpoint in ipairs(require("dap.breakpoints").get(buf)[buf] or {}) do
    current = breakpoint.line == line and breakpoint.condition or current
  end
  vim.ui.input({ prompt = "Break only when", default = current }, function(condition)
    if condition then
      require("dap").set_breakpoint(condition ~= "" and condition or nil)
    end
  end)
end

function M.setup()
  local run = require("javaide.run")

  for name, sign in pairs({
    DapBreakpoint = { text = "●", texthl = "DiagnosticError" },
    DapBreakpointCondition = { text = "◆", texthl = "DiagnosticError" },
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
        run.setup_adapter()
        require("javaide.panel").setup()
      end
      fn()
    end
  end

  local debug = debugger(run.debug)
  local panel = require("javaide.panel")
  -- Function keys as in IntelliJ IDEA. Inside tmux, Shift+F8 arrives as F20, Ctrl+F8 as F32 and so on.
  -- stylua: ignore
  local keys = {
    { { "<S-F10>", "<F22>", "<leader>rr" }, run.run, "Run" },
    { { "<leader>rt" }, run.run_test, "Run Test at Cursor" },
    { { "<leader>rl" }, function() require("javaide.results").focus() end, "Go to Test Results / Back" },
    { { "<leader>rm" }, run.run_task, "Run Maven / Gradle Task" },
    { { "<leader>rc" }, run.choose, "Choose Run Configuration" },
    { { "<leader>ro" }, run.edit_options, "Run Options (Arguments, Environment)" },
    { { "<C-F2>", "<F26>", "<leader>rs", "<leader>ds" }, run.stop, "Stop" },

    { { "<S-F9>", "<F21>" }, debug, "Debug" },
    { { "<F9>", "<leader>dc" }, debugger(function()
      if require("dap").session() then require("dap").continue() else run.debug() end
    end), "Debug / Continue" },
    { { "<leader>dt" }, debugger(run.debug_test), "Debug Test at Cursor" },
    { { "<C-F8>", "<F32>", "<leader>db" }, debugger(dap("toggle_breakpoint")), "Toggle Breakpoint" },
    { { "<F8>", "<leader>dn" }, debugger(dap("step_over")), "Next Line (Step Over)" },
    { { "<F7>", "<leader>di" }, debugger(dap("step_into")), "Step Into" },
    { { "<S-F8>", "<F20>", "<leader>do" }, debugger(dap("step_out")), "Step Out" },
    { { "<leader>de" }, debugger(function() require("dapui").eval(nil, { enter = true }) end), "Evaluate at Cursor" },
    { { "<leader>dx" }, debugger(evaluate), "Evaluate Expression" },
    { { "<leader>dw" }, debugger(set_condition), "Break Only When (Condition)" },
    { { "<leader>dv" }, debugger(panel.variables), "Go to Variables / Back" },
    { { "<leader>df" }, debugger(panel.threads), "Go to Threads and Frames / Back" },
    { { "<leader>dk" }, debugger(panel.input), "Type into the Program (Keyboard) / Back" },
    { { "<leader>da" }, debugger(run.attach), "Attach to a Running JVM" },
    { { "<M-5>", "<leader>du" }, debugger(panel.toggle), "Toggle Panel" },
  }
  for _, key in ipairs(keys) do
    for _, lhs in ipairs(key[1]) do
      vim.keymap.set("n", lhs, key[2], { desc = key[3] })
    end
  end
  vim.keymap.set(
    "x",
    "<leader>de",
    debugger(function()
      require("dapui").eval(nil, { enter = true })
    end),
    { desc = "Evaluate Selection" }
  )

  local group = vim.api.nvim_create_augroup("javaide", {})
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = "java",
    callback = function(event)
      set_indent(event.buf)
      -- Only here: elsewhere it stays LazyVim's command history, which is also on <leader>:
      vim.keymap.set("n", "<leader>sc", function()
        require("javaide.classes").search()
      end, { buffer = event.buf, desc = "Search Class" })
      vim.b[event.buf].autoformat = false -- saving, which every run does, must not rewrite the project's style
      require("javaide.server").attach(event.buf)
    end,
  })
end

return M

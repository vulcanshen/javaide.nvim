-- The panel at the bottom: stack, variables and the terminal of the program while debugging, only the
-- terminal afterwards.
local M = {}

local DEBUGGING, OUTPUT = 1, 2
local terminal ---@type integer? buffer

local function window(filetype)
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == filetype then
      return win
    end
  end
end

--- A new terminal for every program, following the output.
local function new_terminal()
  if terminal and vim.api.nvim_buf_is_valid(terminal) then
    vim.api.nvim_buf_delete(terminal, { force = true })
  end
  terminal = vim.api.nvim_create_buf(false, true)
  vim.bo[terminal].filetype = "javaide-output"
  vim.api.nvim_create_autocmd("TermOpen", {
    buffer = terminal,
    callback = vim.schedule_wrap(function(event)
      for _, win in ipairs(vim.fn.win_findbuf(event.buf)) do
        vim.api.nvim_win_set_cursor(win, { vim.api.nvim_buf_line_count(event.buf), 0 })
      end
    end),
  })
end

local function open(layout)
  require("dapui").close()
  require("dapui").open({ layout = layout })
end

function M.setup()
  new_terminal()
  local function buffer()
    return terminal
  end
  require("dap").defaults.javaide.terminal_win_cmd = buffer
  require("dapui").register_element("javaide_output", { render = function() end, buffer = buffer })
  require("dapui").setup({
    controls = { enabled = false }, -- buttons for the mouse
    layouts = {
      {
        position = "bottom",
        size = 12,
        elements = {
          { id = "stacks", size = 0.2 },
          { id = "scopes", size = 0.4 },
          { id = "javaide_output", size = 0.4 },
        },
      },
      { position = "bottom", size = 12, elements = { "javaide_output" } },
    },
  })
  local listeners = require("dap").listeners
  listeners.on_session.javaide = function(old, session)
    if not session and window("dapui_scopes") then
      if old.config.request == "attach" then
        M.close()
      else
        open(OUTPUT)
      end
    end
  end
  listeners.after.event_output.javaide = function(_, body) -- of the debugger, not of the program
    require("javaide.util").notify(vim.trim(body.output), vim.log.levels.WARN)
  end
  vim.api.nvim_create_autocmd("FileType", {
    group = vim.api.nvim_create_augroup("javaide_panel", {}),
    pattern = { "dapui_stacks", "dapui_scopes", "javaide-output" },
    callback = function(event)
      vim.keymap.set("n", "q", M.close, { buffer = event.buf, desc = "Close Panel" })
    end,
  })
end

--- To be called before a debug session: nvim-dap's own events come when the program runs already.
function M.start()
  require("dapui").close()
  new_terminal()
  open(DEBUGGING)
end

--- The window with the output of the debugged program.
function M.output()
  return window("javaide-output")
end

function M.close()
  require("javaide.results").close()
  if package.loaded.dapui then
    require("dapui").close()
  end
end

function M.toggle()
  if M.output() then
    M.close()
  else
    open(require("dap").session() and DEBUGGING or OUTPUT)
  end
end

local function go(filetype)
  if vim.bo.filetype == filetype then
    vim.cmd.wincmd("p")
  elseif window(filetype) or require("dap").session() then
    if not window(filetype) then
      open(DEBUGGING)
    end
    vim.api.nvim_set_current_win(window(filetype))
  end
end

--- Moves the cursor to the variables, or back.
function M.variables()
  go("dapui_scopes")
end

--- Moves the cursor to the terminal, ready to type, or back.
function M.input()
  go("javaide-output")
  if vim.bo.filetype == "javaide-output" and require("dap").session() then
    vim.cmd.startinsert()
  end
end

return M

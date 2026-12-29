-- The panel at the bottom: stack, variables and output while debugging, only the output afterwards.
local M = {}

local DEBUGGING, OUTPUT = 1, 2

local function window(filetype)
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == filetype then
      return win
    end
  end
end

local function open(layout)
  require("dapui").close()
  require("dapui").open({ layout = layout })
end

function M.setup()
  require("dapui").setup({
    controls = { enabled = false }, -- buttons for the mouse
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
      { position = "bottom", size = 12, elements = { "repl" } },
    },
  })
  local listeners = require("dap").listeners
  listeners.before.launch.javaide = function()
    open(DEBUGGING)
  end
  listeners.on_session.javaide = function(_, session)
    if not session and window("dapui_scopes") then
      open(OUTPUT)
    end
  end
  vim.api.nvim_create_autocmd("FileType", {
    group = vim.api.nvim_create_augroup("javaide_panel", {}),
    pattern = { "dapui_stacks", "dapui_scopes", "dap-repl" },
    callback = function(event)
      vim.keymap.set("n", "q", M.close, { buffer = event.buf, desc = "Close Panel" })
    end,
  })
end

--- The window with the output of the debugged program.
function M.output()
  return window("dap-repl")
end

function M.close()
  require("javaide.results").close()
  if package.loaded.dapui then
    require("dapui").close()
  end
end

function M.toggle()
  if window("dap-repl") then
    M.close()
  else
    open(require("dap").session() and DEBUGGING or OUTPUT)
  end
end

--- Moves the cursor to the variables, or back to the code.
function M.variables()
  if vim.bo.filetype == "dapui_scopes" then
    vim.cmd.wincmd("p")
  elseif require("dap").session() then
    if not window("dapui_scopes") then
      open(DEBUGGING)
    end
    vim.api.nvim_set_current_win(window("dapui_scopes"))
  end
end

return M

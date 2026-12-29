-- The panels: only the terminal of the program while it runs and afterwards. When it is stopped in the
-- debugger, also the variables next to it and the threads on the right.
local stepping = require("javaide.stepping")

local M = {}

local STOPPED, OUTPUT = { 1, 2 }, { 3 } -- numbers of layouts, see setup()
local PANELS = { "dapui_stacks", "dapui_scopes", "javaide-output" } -- filetypes
local terminal ---@type integer? buffer
local keeper ---@type integer? window, see new_terminal()
local wanted = false -- whether to show the panels when the program stops: not after closing them

local function window(filetype)
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == filetype and not vim.api.nvim_win_get_config(win).hide then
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
  -- A terminal is as wide as its widest window, and cuts off its lines for good when that gets narrower.
  -- This one is never seen and keeps the size, see keep_size().
  keeper = vim.api.nvim_open_win(terminal, false, {
    relative = "editor",
    row = 0,
    col = 0,
    width = vim.o.columns,
    height = 1,
    hide = true,
    style = "minimal", -- no columns on the left, they would count
    focusable = false,
    noautocmd = true,
  })
  vim.api.nvim_create_autocmd("TermOpen", {
    buffer = terminal,
    callback = vim.schedule_wrap(function(event)
      for _, win in ipairs(vim.fn.win_findbuf(event.buf)) do
        vim.api.nvim_win_set_cursor(win, { vim.api.nvim_buf_line_count(event.buf), 0 })
      end
    end),
  })
end

--- Before the window of the terminal is closed and after it is opened, so that it does not shrink in between.
local function keep_size()
  local output = window("javaide-output")
  if output and keeper and vim.api.nvim_win_is_valid(keeper) then
    vim.api.nvim_win_set_config(keeper, { height = vim.api.nvim_win_get_height(output) })
  end
end

--- Ends LazyVim's zoom (<leader>wm) of a panel, which must not outlive the window it belongs to.
local function unzoom()
  local zoomed = false
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local filetype = vim.bo[vim.api.nvim_win_get_buf(win)].filetype
    local config = vim.api.nvim_win_get_config(win)
    if vim.tbl_contains(PANELS, filetype) and config.relative ~= "" and not config.hide then
      vim.api.nvim_win_close(win, true)
      zoomed = true
    end
  end
  return zoomed
end

local function open(layouts)
  local focus, typing = vim.bo.filetype, vim.fn.mode() == "t"
  unzoom()
  keep_size()
  require("dapui").close()
  wanted = true
  for _, layout in ipairs(layouts) do
    require("dapui").open({ layout = layout })
  end
  for _, filetype in ipairs(PANELS) do
    local win = window(filetype)
    if win then -- no empty columns on the left
      vim.wo[win][0].signcolumn = "no"
      vim.wo[win][0].statuscolumn = ""
    end
  end
  keep_size()
  local output = window("javaide-output")
  if output then -- follow the newest output
    vim.wo[output][0].wrap = true -- the terminal can be wider, see new_terminal()
    vim.api.nvim_win_set_cursor(output, { vim.api.nvim_buf_line_count(terminal), 0 })
  end
  if vim.tbl_contains(PANELS, focus) and window(focus) then
    vim.api.nvim_set_current_win(window(focus))
    if typing then
      vim.cmd.startinsert()
    end
  end
end

--- nvim-dap-ui separates threads by empty lines, most of which have nothing else to show.
local function hide_empty_lines(buf)
  local namespace = vim.api.nvim_create_namespace("javaide_panel")
  vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
  for i, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, true)) do
    if not line:find("%S") then
      vim.api.nvim_buf_set_extmark(buf, namespace, i - 1, 0, { conceal_lines = "" })
    end
  end
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    vim.wo[win][0].conceallevel = 2
    vim.wo[win][0].concealcursor = "n"
  end
end

--- The layouts for a running program. The output of one we attached to is elsewhere.
local function running(config)
  return config.request == "attach" and {} or OUTPUT
end

--- What was shown when the program was stopped is out of date once it runs. Not for a step that ends at once.
local function when_running()
  vim.defer_fn(function()
    local session = require("dap").session()
    if session and not session.stopped_thread_id then
      stepping.off()
      for _, filetype in ipairs({ "dapui_scopes", "dapui_stacks" }) do
        local win = window(filetype)
        if win then
          local buf = vim.api.nvim_win_get_buf(win)
          vim.bo[buf].modifiable = true
          vim.api.nvim_buf_set_lines(buf, 0, -1, true, {})
          vim.bo[buf].modifiable = false
        end
      end
      if window("dapui_scopes") then
        open(running(session.config))
      end
    end
  end, 300)
end

function M.setup()
  new_terminal()
  local function buffer()
    return terminal
  end
  require("dap").defaults.javaide.terminal_win_cmd = function()
    return terminal, window("javaide-output") -- the program is told the width of this window
  end
  require("dapui").register_element("javaide_output", { render = function() end, buffer = buffer })
  require("dapui").setup({
    controls = { enabled = false }, -- buttons for the mouse
    element_mappings = { stacks = { open = { "<CR>", "o" }, expand = "<Nop>" } },
    layouts = {
      -- The first is the outermost: it has the full width
      { position = "bottom", size = 12, elements = { "scopes", "javaide_output" } },
      { position = "right", size = 0.25, elements = { "stacks" } },
      { position = "bottom", size = 12, elements = { "javaide_output" } },
    },
  })
  local listeners = require("dap").listeners
  listeners.after.event_stopped.javaide = function()
    stepping.on()
    if wanted and not window("dapui_scopes") then
      open(STOPPED)
    end
  end
  listeners.on_session.javaide = function(old, session)
    if not session then
      stepping.off()
    end
    if not session and old.config.request == "attach" then
      M.close()
    elseif not session and window("dapui_scopes") then
      open(OUTPUT)
    end
  end
  for _, request in ipairs({ "continue", "next", "stepIn", "stepOut" }) do
    listeners.after[request].javaide = when_running
  end
  listeners.after.event_output.javaide = function(_, body) -- of the debugger, not of the program
    require("javaide.util").notify(vim.trim(body.output), vim.log.levels.WARN)
  end
  vim.api.nvim_create_autocmd("FileType", {
    group = vim.api.nvim_create_augroup("javaide_panel", {}),
    pattern = PANELS,
    callback = function(event)
      vim.keymap.set("n", "q", function()
        if not unzoom() then
          M.close()
        end
      end, { buffer = event.buf, desc = "Close Panel" })
      if event.match == "dapui_stacks" then
        for key, flags in pairs({ j = "W", k = "bW" }) do -- not onto the hidden lines
          vim.keymap.set("n", key, function()
            vim.fn.search("^.*\\S", flags)
          end, { buffer = event.buf })
        end
        vim.api.nvim_buf_attach(event.buf, false, {
          on_lines = vim.schedule_wrap(function()
            if vim.api.nvim_buf_is_valid(event.buf) then
              hide_empty_lines(event.buf)
            end
          end),
        })
      end
    end,
  })
end

--- To be called before a debug session: nvim-dap's own events come when the program runs already.
---@param config dap.Configuration
function M.start(config)
  require("dapui").close()
  new_terminal()
  open(running(config))
end

--- The window with the output of the debugged program.
function M.output()
  return window("javaide-output")
end

function M.close()
  wanted = false
  require("javaide.results").close()
  if package.loaded.dapui then
    unzoom()
    keep_size()
    require("dapui").close()
  end
end

function M.toggle()
  local session = require("dap").session()
  if M.output() then
    M.close()
  else
    open(session and session.stopped_thread_id and STOPPED or OUTPUT)
  end
end

local function go(filetype)
  if vim.bo.filetype == filetype then
    vim.cmd.wincmd("p")
  elseif window(filetype) or require("dap").session() then
    if not window(filetype) then
      open(filetype == "javaide-output" and OUTPUT or STOPPED)
    end
    vim.api.nvim_set_current_win(window(filetype))
  end
end

--- Moves the cursor to the variables, or back.
function M.variables()
  go("dapui_scopes")
end

--- Moves the cursor to the threads, or back.
function M.threads()
  go("dapui_stacks")
end

--- Moves the cursor to the terminal, ready to type, or back.
function M.input()
  go("javaide-output")
  if vim.bo.filetype == "javaide-output" and require("dap").session() then
    vim.cmd.startinsert()
  end
end

return M

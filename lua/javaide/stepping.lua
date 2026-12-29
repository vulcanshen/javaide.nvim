-- Single keys to step with, only in Java files and only while the program is stopped in the debugger.
local M = {}

local KEYS = {
  n = { "step_over", "Next Line (Step Over)" },
  i = { "step_into", "Step Into" },
  o = { "step_out", "Step Out" },
  c = { "continue", "Continue" },
}
local group = vim.api.nvim_create_augroup("javaide_stepping", {})
local replaced = {} ---@type table<integer, table[]> by buffer, the mappings it had for these keys

local function map(buf)
  replaced[buf] = replaced[buf]
    or vim.api.nvim_buf_call(buf, function()
      return vim
        .iter(vim.tbl_keys(KEYS))
        :map(function(key)
          return vim.fn.maparg(key, "n", false, true)
        end)
        :filter(function(mapping)
          return mapping.buffer == 1
        end)
        :totable()
    end)
  for key, action in pairs(KEYS) do
    vim.keymap.set("n", key, function()
      local dap = require("dap")
      -- Pressed again before the step has ended: nothing, and above all not what the key does to the text
      if dap.session() and dap.session().stopped_thread_id then
        dap[action[1]]()
      end
    end, { buffer = buf, nowait = true, desc = action[2] })
  end
end

function M.on()
  vim.api.nvim_clear_autocmds({ group = group })
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = "java",
    callback = function(event)
      map(event.buf)
    end,
  })
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == "java" then
      map(buf)
    end
  end
end

function M.off()
  vim.api.nvim_clear_autocmds({ group = group })
  for buf, mappings in pairs(replaced) do
    if vim.api.nvim_buf_is_loaded(buf) then
      for key in pairs(KEYS) do
        pcall(vim.keymap.del, "n", key, { buffer = buf })
      end
      vim.api.nvim_buf_call(buf, function()
        for _, mapping in ipairs(mappings) do
          vim.fn.mapset("n", false, mapping)
        end
      end)
    end
  end
  replaced = {}
end

return M

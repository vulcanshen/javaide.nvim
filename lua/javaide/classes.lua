-- Search for a class: those of the project first, then those of the libraries and the JDK.
local server = require("javaide.server")
local util = require("javaide.util")

local M = {}

function M.search()
  util.async(function()
    server.client() -- nothing can be found before the project is loaded
    Snacks.picker.lsp_workspace_symbols({
      title = "Classes",
      filter = {
        default = { "Class", "Interface", "Enum", "Struct" },
        java = { "Class", "Interface", "Enum", "Struct" },
      },
      transform = function(item, ctx)
        item.library = vim.startswith(item.file or "", "jdt:") and 1 or 0
        item.other_name = item.name:lower() == vim.trim(ctx.filter.search):lower() and 0 or 1
      end,
      matcher = { sort_empty = true },
      sort = { fields = { "library", "other_name", "idx" } },
      format = function(item, picker)
        local kind = picker.opts.icons.kinds[item.kind] and item.kind or "Unknown"
        return {
          { picker.opts.icons.kinds[kind], "SnacksPickerIcon" .. kind },
          { " " .. item.name },
          { "  " .. (item.item.containerName or ""), "SnacksPickerComment" },
        }
      end,
    })
  end)
end

return M

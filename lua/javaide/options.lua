-- What a project is run with: environment variables, JVM options and program arguments.
-- Kept in Neovim's data folder and not in the project, there may be passwords in it.
local M = {}

local TEMPLATE = [[
# How to run %s. One per line, no quotes needed. Used from the next run on.

# Environment variables, for everything you run: SPRING_PROFILES_ACTIVE=dev
[env]

# JVM options, for main classes: -Xmx2g
[vm]

# Program arguments, for main classes: --server.port=9090
[args]
]]

local function path(root)
  local name = vim.fs.basename(root) .. "-" .. vim.fn.sha256(root):sub(1, 8)
  return vim.fn.stdpath("data") .. "/javaide.nvim/options/" .. name .. ".ini"
end

function M.edit(root)
  local file = path(root)
  vim.fn.mkdir(vim.fs.dirname(file), "p")
  local fd = vim.uv.fs_open(file, "wx", tonumber("600", 8)) -- fails when it is there already
  if fd then
    vim.uv.fs_write(fd, TEMPLATE:format(vim.fs.basename(root)))
    vim.uv.fs_close(fd)
  end
  vim.cmd.split(vim.fn.fnameescape(file))
end

---@return { env: table<string, string>, vm: string[], args: string[] }
function M.read(root)
  local options = { env = {}, vm = {}, args = {} }
  if not vim.uv.fs_stat(path(root)) then
    return options
  end
  local section
  for number, line in ipairs(vim.fn.readfile(path(root))) do
    line = vim.trim(line)
    local name, value = line:match("^([^=%s]+)%s*=%s*(.*)$")
    if line:match("^%[.*%]$") then
      section = line:sub(2, -2)
    elseif line ~= "" and line:sub(1, 1) ~= "#" then
      if section == "env" and name then
        options.env[name] = value
      elseif section == "vm" or section == "args" then
        table.insert(options[section], line)
      else
        error(("Run options, line %d is not understood: %s"):format(number, line), 0)
      end
    end
  end
  return options
end

return M

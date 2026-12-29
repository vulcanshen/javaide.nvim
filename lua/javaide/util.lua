local M = {}

function M.notify(message, level)
  vim.notify(message, level or vim.log.levels.INFO, { title = "javaide.nvim" })
end

--- Runs fn in a coroutine, so that it can wait without blocking the editor.
function M.async(fn)
  local co = coroutine.create(fn)
  local function step(...)
    local ok, err = coroutine.resume(co, ...)
    if not ok then
      M.notify((tostring(err):gsub("^[^:]+:%d+: ", "")), vim.log.levels.ERROR)
    end
  end
  step()
end

--- Inside async: calls start(done) and returns what done was given.
function M.await(start)
  local co = coroutine.running()
  start(vim.schedule_wrap(function(...)
    local ok, err = coroutine.resume(co, ...)
    if not ok then
      M.notify((tostring(err):gsub("^[^:]+:%d+: ", "")), vim.log.levels.ERROR)
    end
  end))
  return coroutine.yield()
end

--- Inside async: runs a command, returns its output, raises when it fails.
function M.sh(cmd)
  local result = M.await(function(done)
    vim.system(cmd, { text = true }, done)
  end)
  if result.code ~= 0 then
    error(cmd[1] .. " failed: " .. vim.trim(result.stderr or ""), 0)
  end
  return result.stdout
end

--- Moves a finished temporary folder to where it belongs, unless another Neovim was faster.
function M.put_in_place(tmp, path)
  local ok, err = vim.uv.fs_rename(tmp, path)
  if not ok then
    vim.fs.rm(tmp, { recursive = true })
    if not vim.uv.fs_stat(path) then
      error(err, 0)
    end
  end
end

return M

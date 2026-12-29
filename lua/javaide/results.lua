-- The list of tests that ran, from the JUnit reports that both Maven and Gradle write.
local M = {}

---@class javaide.Result
---@field class string
---@field name string
---@field status "failed"|"skipped"|"passed"
---@field message string? why it failed, its first line
---@field file string?
---@field line integer?

local REPORTS =
  { "build/test-results/*/TEST-*.xml", "target/surefire-reports/TEST-*.xml", "target/failsafe-reports/TEST-*.xml" }
local ORDER = { "failed", "skipped", "passed" }
local ICONS = {
  failed = { "✘", "DiagnosticError" },
  skipped = { "○", "DiagnosticWarn" },
  passed = { "✔", "DiagnosticOk" },
}

local window ---@type integer?

local function unescape(text)
  text = text:gsub("&#(x?)(%x+);", function(hex, code)
    return vim.fn.nr2char(tonumber(code, hex == "x" and 16 or 10))
  end)
  return (text:gsub("&(%a+);", { lt = "<", gt = ">", quot = '"', apos = "'", amp = "&" }))
end

local function attributes(tag)
  local result = {}
  for name, value in tag:gmatch('([%w_-]+)="([^"]*)"') do
    result[name] = unescape(value)
  end
  return result
end

---@return javaide.Result[]
function M.parse(xml)
  xml = xml:gsub("<!%[CDATA%[(.-)%]%]>", function(text)
    return (text:gsub("[&<>]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;" }))
  end)
  local results = {}
  local from = 1
  while true do
    local _, tag_end, tag = xml:find("<testcase%s([^>]*)>", from)
    if not tag_end then
      return results
    end
    local test = attributes(tag)
    local result = { class = test.classname, name = test.name, status = "passed" }
    from = tag_end + 1
    if tag:sub(-1) ~= "/" then
      local body_end = xml:find("</testcase>", from, true)
      local body = xml:sub(from, body_end - 1)
      from = body_end
      local kind, failure, stack = body:match("<(failure)%s*([^>]*)>([^<]*)")
      if not kind then
        kind, failure, stack = body:match("<(error)%s*([^>]*)>([^<]*)")
      end
      if kind then
        local why = attributes(failure)
        stack = unescape(stack)
        local message = why.message or vim.trim(stack)
        if why.type and vim.startswith(message, why.type .. ": ") then
          message = message:sub(#why.type + 3)
        end
        result.status = "failed"
        result.message = vim.trim(message):match("^[^\n]*")
        -- The last call in the class of the test, not where the assertion library threw
        for class, line in stack:gmatch("at [^\n]-([%w_.$]+)%.[%w_$<>]+%([^:)\n]+:(%d+)%)") do
          if vim.split(class, "$", { plain = true })[1] == vim.split(result.class, "$", { plain = true })[1] then
            result.line = tonumber(line)
            break
          end
        end
      elseif body:find("<skipped") then
        result.status = "skipped"
      end
    end
    table.insert(results, result)
  end
end

--- Results that were written after a time, failures first.
---@param sources string[] the source folders of the project
---@param since integer seconds
---@return javaide.Result[]
function M.collect(sources, since)
  local modules = {}
  for _, source in ipairs(sources) do
    local module = vim.fs.root(source, { "pom.xml", "build.gradle", "build.gradle.kts" })
    if module then
      modules[module] = true
    end
  end
  local by_status = { failed = {}, skipped = {}, passed = {} }
  for module in vim.spairs(modules) do
    for _, pattern in ipairs(REPORTS) do
      for _, report in ipairs(vim.fn.glob(vim.fn.escape(module, "[]*?{}") .. "/" .. pattern, true, true)) do
        if vim.uv.fs_stat(report).mtime.sec >= since then
          for _, result in ipairs(M.parse(table.concat(vim.fn.readfile(report), "\n"))) do
            local path = "/" .. result.class:gsub("%$.*", ""):gsub("%.", "/") .. ".java"
            for _, source in ipairs(sources) do
              if vim.uv.fs_stat(source .. path) then
                result.file = source .. path
              end
            end
            table.insert(by_status[result.status], result)
          end
        end
      end
    end
  end
  local results = {}
  for _, status in ipairs(ORDER) do
    vim.list_extend(results, by_status[status])
  end
  return results
end

---@param result javaide.Result
local function jump(result)
  if not result.file then
    return
  end
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.bo[vim.api.nvim_win_get_buf(win)].buftype == "" then
      vim.api.nvim_set_current_win(win)
      break
    end
  end
  vim.cmd.edit(vim.fn.fnameescape(result.file))
  if result.line then
    vim.api.nvim_win_set_cursor(0, { math.min(result.line, vim.api.nvim_buf_line_count(0)), 0 })
    vim.cmd("normal! ^")
  else
    -- Gradle calls the runs of a parameterized test "[1] 7", without the method
    local name = result.name:match("^[%a_$][%w_$]*%f[(%z[]")
    local pattern = name and name .. "\\s\\*(" or "class " .. result.class:match("[%w_]+$") .. "\\>"
    vim.fn.cursor(1, 1)
    vim.fn.search("\\V\\<" .. pattern, "cW")
  end
end

function M.close()
  if window and vim.api.nvim_win_is_valid(window) then
    vim.api.nvim_win_close(window, true)
  end
  window = nil
end

--- Shows results beside the output.
---@param results javaide.Result[]
---@param output integer window
function M.show(results, output)
  M.close()
  local count = { failed = 0, skipped = 0, passed = 0 }
  local lines = {}
  for i, result in ipairs(results) do
    count[result.status] = count[result.status] + 1
    local name = result.class:match("[^.]+$") .. "." .. result.name
    lines[i] = ICONS[result.status][1] .. " " .. name .. (result.message and "  " .. result.message or "")
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  local namespace = vim.api.nvim_create_namespace("javaide_results")
  for i, result in ipairs(results) do
    local icon, highlight = unpack(ICONS[result.status])
    vim.api.nvim_buf_set_extmark(buf, namespace, i - 1, 0, { end_col = #icon, hl_group = highlight })
  end
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "javaide-results"
  window = vim.api.nvim_open_win(buf, false, {
    split = "left",
    win = output,
    width = math.floor(vim.o.columns * 0.4),
    style = "minimal",
  })
  vim.wo[window][0].wrap = false
  vim.wo[window][0].cursorline = true
  vim.wo[window][0].winbar = (" Tests: %d failed, %d skipped, %d passed"):format(
    count.failed,
    count.skipped,
    count.passed
  )
  vim.keymap.set("n", "<CR>", function()
    jump(results[vim.api.nvim_win_get_cursor(0)[1]])
  end, { buffer = buf, desc = "Go to Test" })
  vim.keymap.set("n", "q", M.close, { buffer = buf, desc = "Close Test Results" })
end

--- Moves the cursor to the list, or back.
function M.focus()
  if window and vim.api.nvim_win_is_valid(window) then
    if vim.api.nvim_get_current_win() == window then
      vim.cmd.wincmd("p")
    else
      vim.api.nvim_set_current_win(window)
    end
  end
end

return M

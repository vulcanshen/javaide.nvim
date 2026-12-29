-- Run configurations: a main class, a test or a build task, started with or without the debugger.
local build = require("javaide.build")
local jdk = require("javaide.jdk")
local options = require("javaide.options")
local results = require("javaide.results")
local server = require("javaide.server")
local util = require("javaide.util")

local M = {}

---@class javaide.Target
---@field kind "main"|"test"|"task"
---@field name string what the user sees
---@field file string a file of the module it belongs to
---@field class string? of a main or test
---@field method string? of a test
---@field task string?

local selected = {} ---@type table<string, javaide.Target> by project root
local running ---@type { buf: integer, job: integer }?
local address = "localhost:5005" -- last attached to
local debugged ---@type fun(win: integer)? shows the test results of the debug session

--- Inside async.
local function source_paths(client)
  return vim.tbl_map(function(source)
    return source.path
  end, server.command(client, "java.project.listSourcePaths").data)
end

--- Inside async.
local function pick(items, prompt)
  return util.await(function(done)
    vim.ui.select(items, {
      prompt = prompt,
      format_item = function(item)
        return item.name
      end,
    }, done)
  end)
end

-- Targets ---------------------------------------------------------------------

--- Inside async: asks for a class with a main method, the current file first.
---@return javaide.Target?
local function choose_main(client)
  local paths = vim.tbl_filter(vim.uv.fs_stat, source_paths(client))
  local result = util.await(function(done)
    vim.system(
      vim.list_extend({ "rg", "--no-ignore", "-l", "-tjava", [[\bvoid\s+main\s*\(]], "--" }, paths),
      { text = true },
      done
    )
  end)
  local current = vim.api.nvim_buf_get_name(0)
  local found = {}
  local files = vim.split(result.stdout, "\n", { trimempty = true })
  table.sort(files) -- rg returns them in any order. This also puts src/main before src/test
  for _, file in ipairs(files) do
    local package
    for line in io.lines(file) do
      package = line:match("^%s*package%s+([%w_.]+)")
      if package then
        break
      end
    end
    local class = (package and package .. "." or "") .. vim.fn.fnamemodify(file, ":t:r")
    local target = { kind = "main", name = class, class = class, file = file }
    table.insert(found, file == current and 1 or #found + 1, target)
  end
  if #found == 0 then
    error("No class with a main method in this project", 0)
  end
  return #found == 1 and found[1] or pick(found, "Run configuration")
end

--- Inside async: asks for a Maven phase or Gradle task.
---@return javaide.Target?
local function choose_task(client)
  local file = vim.api.nvim_buf_get_name(0)
  if not vim.uv.fs_stat(file) then
    error("Open a file of the project first", 0)
  end
  local tasks = vim.tbl_map(function(task)
    return { kind = "task", name = task, task = task, file = file }
  end, build.tasks(client.root_dir, file))
  return pick(tasks, "Build task")
end

--- The test method the cursor is in, else its class.
---@return javaide.Target
local function test_at_cursor()
  local function text(node)
    return vim.treesitter.get_node_text(node, 0)
  end
  vim.treesitter.get_parser(0, "java"):parse()
  local classes, method, package = {}, nil, nil
  local node = vim.treesitter.get_node()
  while node do
    local name = node:field("name")[1]
    if node:type() == "method_declaration" and #classes == 0 then
      local modifiers = node:child(0)
      if modifiers and text(modifiers):find("@[%w.]*Test") then -- also @ParameterizedTest, @TestFactory...
        method = text(name)
      end
    elseif node:type() == "class_declaration" then
      table.insert(classes, 1, text(name))
    elseif node:type() == "program" then
      for child in node:iter_children() do
        if child:type() == "package_declaration" then
          package = text(child):match("package%s+([%w_.]+)")
        end
      end
    end
    node = node:parent()
  end
  local class = #classes > 0 and table.concat(classes, "$") or vim.fn.expand("%:t:r")
  return {
    kind = "test",
    name = class .. (method and "." .. method or ""),
    file = vim.api.nvim_buf_get_name(0),
    class = (package and package .. "." or "") .. class,
    method = method,
  }
end

-- Starting --------------------------------------------------------------------

--- Inside async: compiles what changed. Returns false when the user does not want to go on.
local function compile(client)
  local SUCCEEDED = 1
  if server.request(client, "java/buildWorkspace", false) == SUCCEEDED then
    return true
  end
  local answer = util.await(function(done)
    vim.ui.select({ "Show problems", "Run anyway" }, { prompt = "The project has errors" }, done)
  end)
  if answer == "Show problems" then
    vim.diagnostic.setqflist({ severity = vim.diagnostic.severity.ERROR })
  end
  return answer == "Run anyway"
end

--- Inside async: the command that starts a target.
---@return string[]?
local function command(client, target, debug, opts)
  if target.kind == "test" then
    return build.test(client.root_dir, target, debug)
  elseif target.kind == "task" then
    return build.task(client.root_dir, target, debug)
  end
  -- The language server has compiled the classes already, no need for the build tool
  if not compile(client) then
    return
  end
  local uri = vim.uri_from_fname(target.file)
  local in_tests = server.command(client, "java.project.isTestFile", uri)
  local scope = vim.json.encode({ scope = in_tests and "test" or "runtime" })
  local paths = server.command(client, "java.project.getClasspaths", uri, scope)
  local VM, ENTRIES = "org.eclipse.jdt.ls.core.vm.location", "org.eclipse.jdt.ls.core.classpathEntries"
  local settings = server.command(client, "java.project.getSettings", uri, { VM, ENTRIES })
  -- With Gradle, the classes of the tests are always in the classpath, but not the libraries they need
  local tests = {}
  for _, entry in ipairs(in_tests and {} or settings[ENTRIES] or {}) do
    if entry.output and (entry.attributes or {}).test == "true" then
      tests[entry.output] = true
    end
  end
  local cmd = { settings[VM] .. "/bin/java" }
  if debug then
    table.insert(cmd, build.JDWP)
  end
  vim.list_extend(cmd, opts.vm)
  local classpath = vim.tbl_filter(function(path)
    return not tests[path]
  end, vim.list_extend(paths.classpaths, paths.modulepaths))
  vim.list_extend(cmd, { "-cp", table.concat(classpath, ":"), target.class })
  return vim.list_extend(cmd, opts.args)
end

--- What to call when the target has ended, with the window of its output.
local function show_results(target, sources)
  local since = os.time()
  return function(win)
    local list = target.kind ~= "main" and results.collect(sources, since) or {}
    if #list > 0 then
      results.show(list, win)
    end
  end
end

local function open_terminal(name, cmd, cwd, env, ended)
  require("javaide.panel").close() -- one panel at the bottom at a time
  local buf = vim.api.nvim_create_buf(false, true)
  -- Not Snacks.terminal: with the cursor in it, the first :qa only closes the terminal
  local win = vim.api.nvim_open_win(buf, false, { split = "below", win = -1, height = 12, style = "minimal" })
  vim.wo[win][0].winbar = " Run: " .. name:gsub("%%", "%%%%")
  local job = vim.api.nvim_buf_call(buf, function()
    return vim.fn.jobstart(cmd, {
      cwd = cwd,
      env = next(env) and env,
      term = true,
      on_exit = function()
        if running and running.buf == buf and vim.api.nvim_win_is_valid(win) then
          ended(win)
        end
      end,
    })
  end)
  vim.api.nvim_win_set_cursor(win, { vim.api.nvim_buf_line_count(buf), 0 }) -- follow the output
  running = { buf = buf, job = job }
  vim.keymap.set("n", "q", M.stop, { buffer = buf, desc = "Stop and Close" })
end

--- Inside async: a debug session takes a moment to end, and must not be mistaken for the next one.
local function stop_and_wait()
  util.await(function(done)
    if not (package.loaded.dap and require("dap").session()) then
      M.stop()
      return done()
    end
    local listeners = require("dap").listeners.on_session
    listeners.javaide_stop = function(_, session)
      if not session then
        listeners.javaide_stop = nil
        done()
      end
    end
    M.stop()
  end)
end

--- Starts what choose returns, and makes it the selected run configuration.
---@param choose fun(client: vim.lsp.Client): javaide.Target?
---@param debug boolean
local function start(choose, debug)
  util.async(function()
    local client = server.client()
    local target = choose(client)
    if not target then
      return
    end
    selected[client.root_dir] = target
    vim.cmd("silent wall")
    local opts = options.read(client.root_dir)
    local cmd = command(client, target, debug, opts)
    if not cmd then
      return
    end
    local sources = source_paths(client)
    stop_and_wait()
    local ended = show_results(target, sources)
    if debug then
      debugged = ended
      local config = {
        type = "javaide",
        request = "launch",
        name = target.name,
        command = cmd,
        cwd = client.root_dir,
        environment = opts.env,
        sourcePaths = sources,
      }
      require("javaide.panel").start(config)
      require("dap").run(config)
    else
      open_terminal(target.name, cmd, client.root_dir, opts.env, ended)
    end
  end)
end

local function current(client)
  return selected[client.root_dir] or choose_main(client)
end

function M.run()
  start(current, false)
end

function M.debug()
  start(current, true)
end

function M.run_test()
  start(test_at_cursor, false)
end

function M.debug_test()
  start(test_at_cursor, true)
end

function M.run_task()
  start(choose_task, false)
end

function M.attach()
  util.async(function()
    local client = server.client()
    local answer = util.await(function(done)
      vim.ui.input({ prompt = "Attach to", default = address }, done)
    end)
    if not answer or answer == "" then
      return
    end
    address = answer
    local host, port = answer:match("^(.-):?(%d+)$")
    if not port then
      error("Not a host and port: " .. answer, 0)
    end
    stop_and_wait()
    local config = {
      type = "javaide",
      request = "attach",
      name = answer,
      host = host ~= "" and host or "localhost",
      port = port,
      sourcePaths = source_paths(client),
    }
    require("javaide.panel").start(config)
    require("dap").run(config)
  end)
end

function M.edit_options()
  util.async(function()
    options.edit(server.client().root_dir)
  end)
end

function M.choose()
  util.async(function()
    local client = server.client()
    local target = choose_main(client)
    if target then
      selected[client.root_dir] = target
      util.notify("Run configuration: " .. target.name)
    end
  end)
end

function M.stop()
  debugged = nil
  results.close()
  if running then
    vim.fn.jobstop(running.job)
    if vim.api.nvim_buf_is_valid(running.buf) then
      vim.api.nvim_buf_delete(running.buf, { force = true })
    end
    running = nil
  end
  if package.loaded.dap and require("dap").session() then
    require("dap").terminate()
  end
end

--- Inside async: compiles the debug adapter when it is new or has changed.
local function adapter_classes()
  local sources = vim.api.nvim_get_runtime_file("adapter/javaide/*.java", true)
  local code = {}
  for _, file in ipairs(sources) do
    table.insert(code, table.concat(vim.fn.readfile(file), "\n"))
  end
  local classes = vim.fn.stdpath("cache") .. "/javaide.nvim/adapter-" .. vim.fn.sha256(table.concat(code)):sub(1, 12)
  if not vim.uv.fs_stat(classes) then
    vim.fn.mkdir(vim.fs.dirname(classes), "p")
    local tmp = assert(vim.uv.fs_mkdtemp(classes .. "-XXXXXX"))
    util.sh(vim.list_extend({ jdk.at_least(server.JDK) .. "/bin/javac", "-d", tmp }, sources))
    util.put_in_place(tmp, classes)
  end
  return classes
end

function M.setup_adapter()
  require("dap").listeners.on_session.javaide_results = function(_, session)
    if not session and debugged then
      local ended = debugged
      debugged = nil
      vim.schedule(function() -- the panel has changed to only the output by then
        local win = require("javaide.panel").output()
        if win then
          ended(win)
        end
      end)
    end
  end
  require("dap").adapters.javaide = function(callback)
    util.async(function()
      callback({
        type = "executable",
        command = jdk.at_least(server.JDK) .. "/bin/java",
        args = { "-cp", adapter_classes(), "javaide.Main" },
      })
    end)
  end
end

return M

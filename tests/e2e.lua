-- Opens a project, debugs it with the keys a user presses, changes it, debugs and runs it again.
local project = vim.env.PROJECT
local main = project == "maven" and "app/src/main/java/demo/App.java" or "src/main/java/demo/App.java"
local started = vim.uv.hrtime()

local function check(what, ok, detail)
  local seconds = (vim.uv.hrtime() - started) / 1e9
  io.write(("%s %-6s %5.1fs %s\n"):format(ok and "ok  " or "FAIL", project, seconds, what))
  if not ok then
    io.write("     " .. vim.inspect(detail) .. "\n" .. vim.fn.execute("messages") .. "\n")
    for _, n in ipairs(Snacks.notifier.get_history()) do
      io.write("     notify: " .. n.msg .. "\n")
    end
    vim.cmd("cq")
  end
end

local function wait_for(what, fn, ms)
  local result
  local ok = vim.wait(ms or 60000, function()
    result = fn()
    return result
  end, 20)
  check(what, ok, result)
  return result
end

local function line_of(text)
  return vim.fn.search("\\V" .. text, "nw")
end

local function press(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
end

local answer, offered = "demo.App", nil
vim.ui.select = function(items, opts, done)
  offered = vim.tbl_map(function(item)
    return item.file or item
  end, items)
  for _, item in ipairs(items) do
    if item.name == answer then
      return done(item)
    end
  end
  check("unexpected question: " .. opts.prompt, false, items)
end

local function test()
  vim.cmd.edit(main)
  local buf = vim.api.nvim_get_current_buf()
  local client = wait_for("language server started", function()
    return vim.lsp.get_clients({ name = "jdtls" })[1]
  end)
  check("project root", vim.uv.fs_realpath(client.root_dir) == vim.uv.fs_realpath("."), client.root_dir)
  local loaded
  require("javaide.util").async(function()
    loaded = require("javaide.server").client()
  end)
  wait_for("project loaded", function()
    return loaded
  end, 180000) -- the first time, Gradle is downloaded
  vim.wait(1500)
  local errors = vim.diagnostic.get(nil, { severity = vim.diagnostic.severity.ERROR })
  check("no false errors", #errors == 0, errors)
  check("goto definition is mapped", vim.fn.maparg("gd", "n", false, true).buffer == 1)

  -- Saving keeps the style of the project
  local style = { "package demo;", "", "class Four {", "    int  a;", "}" }
  local four = vim.fs.dirname(main) .. "/Four.java"
  vim.fn.writefile(style, four)
  check("indent of a file with two spaces", vim.bo.shiftwidth == 2, vim.bo.shiftwidth)
  vim.cmd.edit(four)
  check("indent of a file with four spaces", vim.bo.shiftwidth == 4, vim.bo.shiftwidth)
  wait_for("language server attached to the new file", function()
    return vim.lsp.get_clients({ bufnr = 0, name = "jdtls" })[1]
  end)
  vim.api.nvim_buf_set_lines(0, 4, 4, true, { "    int  b;" })
  vim.cmd.write()
  table.insert(style, 5, "    int  b;")
  check("saving does not reformat", vim.deep_equal(vim.fn.readfile(four), style), vim.fn.readfile(four))
  vim.api.nvim_set_current_buf(buf)

  local row = line_of("String message") - 1
  local declaration = vim.api.nvim_buf_get_lines(buf, row, row + 1, true)[1]
  local begin = vim.uv.hrtime()
  local items = client:request_sync("textDocument/completion", {
    textDocument = { uri = vim.uri_from_bufnr(buf) },
    position = { line = row, character = #declaration - 4 },
  }, 40000, buf)
  io.write(
    ("     %.1fs for the first completion, while the server is still indexing\n"):format(
      (vim.uv.hrtime() - begin) / 1e9
    )
  )
  check("completion", items and items.result and #(items.result.items or items.result) > 0, items)

  press(" ro")
  wait_for("run options open", function()
    return vim.api.nvim_buf_get_name(0):find("%.ini$")
  end)
  for section, line in pairs({ env = "DEMO=a = b", vm = "-Ddemo=on", args = "two words" }) do
    vim.fn.append(line_of("[" .. section .. "]"), line)
  end
  vim.cmd.close() -- not saved: running does that

  -- Debugging
  local stops, ended = {}, 0
  local function break_at(text)
    vim.api.nvim_set_current_win(vim.fn.bufwinid(buf))
    vim.api.nvim_win_set_cursor(0, { line_of(text), 0 })
    press("<F32>")
  end
  break_at("return message;")
  break_at("int twice")
  local dap = require("dap")
  dap.listeners.after.event_stopped.test = function(_, body)
    stops[#stops + 1] = body
  end
  local function output()
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if vim.bo[b].filetype == "javaide-output" then
        return table.concat(vim.api.nvim_buf_get_lines(b, 0, -1, true), "\n")
      end
    end
  end
  dap.listeners.after.event_terminated.test = function()
    ended = ended + 1
  end

  local stale -- the frame before the last key press, nvim-dap keeps it until it has the new one
  local function frame()
    local session = dap.session()
    local current = session and session.stopped_thread_id and session.current_frame
    return current and current.id ~= stale and current
  end
  local function go(keys)
    stale = frame() and frame().id
    press(keys)
  end
  local function ask(command, arguments)
    local done, err, result
    dap.session():request(command, arguments, function(e, r)
      done, err, result = true, e, r
    end)
    vim.wait(5000, function()
      return done
    end, 5)
    return result, err
  end
  local function variables(reference)
    local found = {}
    for _, v in ipairs(ask("variables", { variablesReference = reference }).variables) do
      found[v.name] = v
    end
    return found
  end
  local function locals()
    return variables(ask("scopes", { frameId = frame().id }).scopes[1].variablesReference)
  end
  local function stopped_at(text, count)
    local line = vim.fn.bufwinid(buf) ~= -1
      and vim.api.nvim_buf_call(buf, function()
        return line_of(text)
      end)
    wait_for("stopped at " .. text, function()
      return #stops == count and frame() and frame().line == line
    end)
    return locals()
  end

  local function own_key(key) -- what a key does in the code only
    local mapping = vim.api.nvim_buf_call(buf, function()
      return vim.fn.maparg(key, "n", false, true)
    end)
    return mapping.buffer == 1 and mapping.desc or nil
  end
  vim.keymap.set("n", "o", "o", { buffer = buf, desc = "mine" })
  check("n is not for stepping yet", own_key("n") == nil, own_key("n"))

  begin = vim.uv.hrtime()
  go("<F21>")
  local vars = stopped_at("return message;", 1)
  io.write(("     %.1fs from the key press to the breakpoint\n"):format((vim.uv.hrtime() - begin) / 1e9))
  check("local variable", vars.message.value == '"v1 小明"', vars)
  check("fields of an object", variables(vars.person.variablesReference).age.value == "20")
  local value = ask("evaluate", { expression = "person.name", frameId = frame().id })
  local threads = vim.inspect(ask("threads").threads)
  check("threads of the program only", threads:find("main") and not threads:find("Finalizer"), threads)
  check("evaluate a field", value and value.result == '"小明"', value)
  local function evaluate(expression)
    local result, err = ask("evaluate", { expression = expression, frameId = frame().id })
    return result and result.result or err and tostring(err.message or vim.inspect(err)) or "no answer"
  end
  for expression, expected in pairs({
    ["1 + 2 * 3"] = "7",
    ["(double) 7 / 2"] = "3.5",
    ["7 / 2 + 1L"] = "4",
    ["-1 >>> 28"] = "15",
    ["'a' + 1"] = "98",
    ['message + "!" + 1 + null'] = '"v1 小明!1null"',
    ["message.length() > 3 && person != null"] = "true",
    ["message == null ? 1 : 2"] = "2",
    ["message.substring(1, 2)"] = '"1"',
    ["message instanceof CharSequence"] = "true",
    ["List.of(1, 2, 3).get(1) + 1"] = "3",
    ["Math.max(1, 5L)"] = "5",
    ['java.time.DayOfWeek.valueOf("FRIDAY")'] = "FRIDAY",
    ['String.format("%s-%d", message, 3)'] = '"v1 小明-3"',
    ['new StringBuilder("ab").reverse().toString()'] = '"ba"',
    ['"a,b".split(",")[1]'] = '"b"',
    ["greet(person)"] = '"v1 小明"', -- there is a breakpoint in it
    [(project == "maven" and "person.getAge()" or "person.age()") .. " + 1"] = "21",
    ["nope"] = "Cannot find nope",
    ["message.nope()"] = "No method nope",
    ["message.charAt(99)"] = "java.lang.StringIndexOutOfBoundsException",
    ["1 +"] = "Not a Java expression",
  }) do
    local result = evaluate(expression)
    check("evaluate " .. expression, result:sub(1, #expected) == expected, result)
  end

  local code = vim.api.nvim_get_current_win()
  vim.ui.input = function(_, done)
    done("message.length()")
  end
  press(" dx")
  wait_for("evaluate what is typed", function()
    return vim.bo.filetype == "dapui_hover" and vim.fn.getline(1):find("= 5", 1, true)
  end)
  press("q")
  wait_for("and close it", function()
    return vim.api.nvim_get_current_win() == code
  end)
  vim.fn.search("person")
  press(" de")
  wait_for("evaluate at the cursor", function()
    return vim.bo.filetype == "dapui_hover" and vim.fn.getline(1):find("person")
  end)
  press("q")
  wait_for("q closes it", function()
    return vim.api.nvim_get_current_win() == code
  end)
  press(" dv")
  check("go to the variables", vim.bo.filetype == "dapui_scopes", vim.bo.filetype)
  press(" dv")
  check("and back", vim.api.nvim_get_current_win() == code)
  go("<F20>")
  wait_for("step out", function()
    return #stops == 2 and frame() and frame().name == "App.main"
  end)
  go("<F8>")
  wait_for("step over", function()
    return #stops == 3 and frame() and frame().name == "App.main"
  end)
  vars = locals()
  check(
    "list",
    vars.numbers.value:find("size 3") and variables(vars.numbers.variablesReference)["[2]"].value == "3",
    vars
  )
  check("map", variables(vars.ages.variablesReference)['"a"'].value == "1", vars.ages)

  vim.ui.input = function(_, done)
    done("n.equals(2)")
  end
  vim.api.nvim_win_set_cursor(0, { line_of("int twice"), 0 })
  press(" dw")
  go("<F9>")
  vars = stopped_at("int twice", 4)
  check("breakpoint in a lambda, with a condition", vars.n.value == "2", vars)
  break_at("int twice") -- removes it while the program is suspended
  vim.wait(200)
  go("<F9>")
  wait_for("program ended", function()
    return ended == 1
  end)
  check("program output", output():find("2\n4\n6\n") and output():find("小明"), output())
  check("run options when debugging", output():find("two words a = b on", 1, true), output())

  local function panel()
    local filetypes = {}
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      local filetype = vim.bo[vim.api.nvim_win_get_buf(win)].filetype
      local hidden = vim.api.nvim_win_get_config(win).hide
      if not hidden and (filetype:find("^dap") or filetype == "javaide-output") then
        table.insert(filetypes, filetype)
      end
    end
    return table.concat(filetypes, " ")
  end
  wait_for("only the output is left when the program has ended", function()
    return panel() == "javaide-output"
  end)
  press(" du")
  check("the panel closes", panel() == "", panel())
  press(" du")
  check("the panel opens", panel() == "javaide-output", panel())
  vim.cmd.wincmd("j")
  press("q")
  check("q closes the panel", panel() == "", panel())

  -- Change the code and debug again
  wait_for("session closed", function()
    return dap.session() == nil
  end)
  vim.api.nvim_buf_set_lines(buf, row, row + 1, true, { (declaration:gsub("v1", "v2")) })
  begin = vim.uv.hrtime()
  go("<F21>")
  vars = stopped_at("return message;", 5)
  io.write(
    ("     %.1fs from the key press to the breakpoint, after a change\n"):format((vim.uv.hrtime() - begin) / 1e9)
  )
  check("debugs the changed code", vars.message.value == '"v2 小明"', vars)

  -- Single keys while it is stopped
  local text = vim.api.nvim_buf_get_lines(buf, 0, -1, true)
  go("o")
  wait_for("o steps out", function()
    return #stops == 6 and frame() and frame().name == "App.main"
  end)
  go("n")
  stopped_at("numbers.forEach", 7)
  go("i")
  stopped_at("int twice", 8)
  press("nioc") -- faster than the steps
  wait_for("keys pressed too early are ignored", function()
    return #stops == 9 and frame()
  end)
  check("and do not change the code", vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, true), text))
  press("c")
  wait_for("c continues to the end", function()
    return ended == 2 and dap.session() == nil
  end)
  check("n is as before", own_key("n") == nil, own_key("n"))
  check("o is the user's again", own_key("o") == "mine", own_key("o"))

  -- Running
  press("<F22>")
  local function terminal()
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if vim.bo[b].buftype == "terminal" and vim.bo[b].filetype ~= "javaide-output" then
        return table.concat(vim.api.nvim_buf_get_lines(b, 0, -1, false), "\n")
      end
    end
    return ""
  end
  local function shows(what, ...)
    local texts = { ... }
    wait_for(what, function()
      return vim.iter(texts):all(function(text)
        return terminal():find(text, 1, true)
      end)
    end, 60000)
  end
  shows("run shows the output", "v2 小明")
  shows("run options when running", "two words a = b on")

  check("the run panel replaces the debug panel", panel() == "", panel())

  -- Typing into a program that is being debugged
  local echo = vim.fs.dirname(main) .. "/Echo.java"
  vim.fn.writefile({
    "package demo;",
    "",
    "public class Echo {",
    "  public static void main(String[] args) throws Exception {",
    [[    System.out.println("x".repeat(500));]],
    '    var main = Echo.class.getMethod("main", String[].class);',
    '    System.out.println("parameter: " + main.getParameters()[0].getName());',
    '    System.out.println("tests: " + Echo.class.getResource("AppTest.class"));',
    "    String line = new java.util.Scanner(System.in).nextLine();",
    '    System.out.println("got " + line);',
    "  }",
    "}",
  }, echo)
  vim.cmd.edit(echo)
  buf = vim.api.nvim_get_current_buf()
  wait_for("language server attached to Echo", function()
    return vim.lsp.get_clients({ bufnr = 0, name = "jdtls" })[1]
  end)
  answer = "demo.Echo"
  press(" rc")
  wait_for("other main chosen", function()
    return vim.fn.execute("messages"):find("Run configuration: demo.Echo", 1, true)
  end)
  local first = table.remove(offered, 1)
  local sorted = vim.deepcopy(offered)
  table.sort(sorted)
  check("the current file is offered first, then in order", first:find("Echo") and vim.deep_equal(offered, sorted), offered)
  break_at("got")
  local count = #stops + 1
  stale = nil
  press("<F21>")
  wait_for("program started", function()
    return dap.session()
      and vim.iter(vim.api.nvim_list_bufs()):any(function(b)
        return vim.bo[b].filetype == "javaide-output" and vim.bo[b].buftype == "terminal"
      end)
  end)
  press(" dk")
  check("cursor is in the terminal", vim.bo.filetype == "javaide-output", vim.bo.filetype)
  local width = vim.api.nvim_win_get_width(0)
  check("only the terminal while running", panel() == "javaide-output", panel())
  vim.api.nvim_chan_send(vim.bo.channel, "小明 hello\n")
  wait_for("stops after the input", function()
    return #stops == count and frame()
  end)
  wait_for("no output is lost in a narrower window", function()
    return select(2, output():gsub("x", "")) == 500
  end)
  local widest = 0
  for _, l in ipairs(vim.split(output(), "\n")) do
    widest = math.max(widest, #l:match("^x*"))
  end
  local open_panels = panel()
  check("variables and threads when stopped", open_panels:find("scopes") and open_panels:find("stacks"), open_panels)
  check("output is as wide as its window", widest == width, { widest, width })
  check("the tests are not in the classpath of a main", output():find("tests: null", 1, true), output())
  local parameter = project == "maven" and "arg0" or "args" -- Maven's own setting is used, and it is off
  check("names of parameters", output():find("parameter: " .. parameter, 1, true), output())
  check("the program got it", locals().line.value == '"小明 hello"', locals())
  press("<F26>")
  wait_for("Echo stopped", function()
    return dap.session() == nil
  end)

  -- Attaching
  local port = tostring(({ maven = 15005, gradle = 15006, ["gradle-kts"] = 15007 })[project])
  vim.fn.writefile({
    "package demo;",
    "",
    "public class Echo {",
    "  public static void main(String[] args) throws Exception {",
    "    for (int i = 0; i < 1000; i++) {",
    "      Thread.sleep(20);",
    "    }",
    "  }",
    "}",
  }, echo)
  vim.cmd("edit!")
  local classes = vim.fn.tempname()
  vim.fn.system({ "javac", "-g", "-d", classes, echo })
  local agent = "-agentlib:jdwp=transport=dt_socket,server=y,suspend=n,address=" .. port
  local other = vim.system({ "java", agent, "-cp", classes, "demo.Echo" })
  vim.wait(1000)
  vim.ui.input = function(_, done)
    done(port)
  end
  dap.clear_breakpoints()
  break_at("Thread.sleep")
  count, stale = #stops + 1, nil
  press(" da")
  wait_for("attach: stopped", function()
    return #stops == count and frame()
  end)
  check("attach: variables", tonumber(locals().i.value) > 0, locals())
  press(" df")
  local right, bottom = vim.api.nvim_get_current_win(), vim.fn.win_findbuf(vim.fn.bufnr("DAP Scopes"))[1]
  local below = vim.api.nvim_win_get_position(right)[1] + vim.api.nvim_win_get_height(right)
  check("threads are above the bottom panels", below <= vim.api.nvim_win_get_position(bottom)[1], vim.fn.winlayout())
  check("go to the threads", vim.bo.filetype == "dapui_stacks", vim.bo.filetype)
  wait_for("threads are listed", function()
    return vim.api.nvim_buf_line_count(0) > 3
  end)
  vim.cmd("normal! gg")
  local shown = 0
  wait_for("no empty lines between threads", function()
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, true)
    shown = #vim.tbl_filter(function(line)
      return line:find("%S")
    end, lines)
    return shown > 2 and vim.api.nvim_win_text_height(0, {}).all == shown
  end)
  Snacks.zen.zoom() -- <leader>wm, which LazyVim only maps when there is a screen
  check("zoom", vim.api.nvim_win_get_config(0).relative ~= "" and vim.bo.filetype == "dapui_stacks")
  press("q")
  check("q ends the zoom only", vim.api.nvim_win_get_config(0).relative == "" and panel():find("dapui_stacks"), panel())
  vim.api.nvim_set_current_win(vim.fn.win_findbuf(vim.fn.bufnr("DAP Stacks"))[1])
  vim.cmd("normal! gg")
  vim.fn.search("Echo")
  press("<CR>")
  check("Enter goes to the code of a frame", vim.api.nvim_buf_get_name(0):find("Echo.java", 1, true))
  check("n steps", own_key("n") ~= nil)
  dap.clear_breakpoints()
  press(" dc")
  wait_for("variables are cleared when the program goes on", function()
    return vim.api.nvim_buf_line_count(vim.fn.bufnr("DAP Scopes")) == 1
  end)
  wait_for("attach: no panels while running", function()
    return panel() == ""
  end)
  check("n does not step while running", own_key("n") == nil, own_key("n"))
  press("<F26>")
  wait_for("attach: left", function()
    return dap.session() == nil and panel() == ""
  end)
  vim.wait(300)
  check("the other program goes on", not other:is_closing())
  other:kill(9)

  -- A main among the tests
  local helper = vim.fs.dirname((main:gsub("src/main", "src/test"))) .. "/Helper.java"
  vim.fn.writefile({
    "package demo;",
    "",
    "public class Helper {",
    "  public static void main(String[] args) {",
    "    System.out.println(org.junit.jupiter.api.Test.class);",
    "  }",
    "}",
  }, helper)
  vim.cmd.edit(helper)
  wait_for("language server attached to Helper", function()
    return vim.lsp.get_clients({ bufnr = 0, name = "jdtls" })[1]
  end)
  answer = "demo.Helper"
  press(" rc")
  wait_for("main among the tests chosen", function()
    return vim.fn.execute("messages"):find("Run configuration: demo.Helper", 1, true)
  end)
  press("<F22>")
  shows("it has the libraries of the tests", "interface org.junit.jupiter.api.Test")
  vim.fn.delete(helper)
  vim.fn.delete(echo)

  -- Tests, through Maven or Gradle
  local gradle = project ~= "maven"
  local finished = gradle and "BUILD" or "Total time"
  vim.cmd.edit((main:gsub("main/java/demo/App", "test/java/demo/AppTest")))
  buf = vim.api.nvim_get_current_buf()
  local function at(text)
    vim.api.nvim_set_current_win(vim.fn.bufwinid(buf))
    vim.api.nvim_win_set_cursor(0, { line_of(text), 4 })
  end
  break_at("assertEquals(3, sum)")
  go(" dt")
  count = #stops + 1
  wait_for("debug one test: stopped", function()
    return #stops == count and frame() and frame().line == line_of("assertEquals(3, sum)")
  end, 60000)
  check("variable in a test", locals().sum.value == "3", locals())
  press(" dt") -- again, while it is suspended
  count = count + 1
  wait_for("debugging starts over", function()
    return #stops == count and frame() and frame().line == line_of("assertEquals(3, sum)")
  end, 60000)
  local closed = ended + 1
  go("<F9>")
  wait_for("debug one test: ended", function()
    return ended == closed and dap.session() == nil
  end, 60000)
  wait_for("list after debugging", function()
    return vim.iter(vim.api.nvim_list_wins()):any(function(win)
      local b = vim.api.nvim_win_get_buf(win)
      return vim.bo[b].filetype == "javaide-results"
        and vim.api.nvim_buf_get_lines(b, 0, -1, true)[1]:find("✔ AppTest.passes")
    end)
  end)
  check("only that test ran", output():find("passes ran a = b") and not output():find("fails ran"), output())

  at("fails ran")
  press(" rt")
  shows("a failing test says why", "fails ran", "expected: <3> but was: <4>", finished)
  check("only the failing test ran", not terminal():find("passes ran"), terminal())
  at("number ")
  press(" rt")
  shows("parameterized test", "number 7", "number 8", finished)
  at("nested ran")
  press(" rt")
  shows("nested test", "nested ran", finished)
  vim.api.nvim_win_set_cursor(0, { line_of("class AppTest"), 0 })
  press(" rt")
  shows("whole test class", "passes ran", "fails ran", "number 8", finished)
  local function list()
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      local b = vim.api.nvim_win_get_buf(win)
      if vim.bo[b].filetype == "javaide-results" then
        return vim.api.nvim_buf_get_lines(b, 0, -1, true)
      end
    end
  end
  wait_for("list of the tests", list)
  local lines = list()
  check("failures first, with the reason", lines[1]:find("✘ AppTest.fails.*expected: <3> but was: <4>"), lines)
  check("all tests are listed", #lines == 5 and table.concat(lines):find("Inner.nested"), lines)
  press(" rl")
  press("<CR>")
  local at_failure = vim.api.nvim_get_current_line():find("assertEquals(3, 4)", 1, true)
  check("Enter goes to the failing line", at_failure, vim.api.nvim_get_current_line())
  press(" rl")
  vim.fn.search("nested")
  press("<CR>")
  local passed = vim.api.nvim_get_current_line()
  press(" rl")
  vim.fn.search("\\[1\\]")
  press("<CR>")
  check(
    "Enter goes to a parameterized test",
    vim.api.nvim_get_current_line():find(gradle and "class AppTest" or "void parameterized"),
    vim.fn.line(".")
  )
  check("Enter goes to a test that passed", passed:find("void nested"), passed)

  -- Searching for a class
  local function search(name)
    vim.cmd.edit(main)
    press(" sc")
    local picker = wait_for("search for a class opens", function()
      return Snacks.picker.get({ source = "lsp_workspace_symbols" })[1]
    end)
    picker.input:set(nil, name)
    picker:find()
    wait_for("classes found: " .. name, function()
      return not picker:is_active() and picker:count() > 0 and picker:items()[1].name:find(name, 1, true)
    end)
    return picker, picker:items()
  end
  local picker, found = search("App")
  local files = vim.tbl_map(function(item)
    return item.file
  end, found)
  check("class of the project first", found[1].name == "App" and files[1]:find("App.java", 1, true), files)
  check("classes of the JDK after it", files[#files]:find("^jdt:"), files)
  picker:close()
  picker, found = search("ArrayList")
  check("exact name first", found[1].name == "ArrayList", found[1].name)
  picker:action("confirm")
  wait_for("the class of the JDK opens", function()
    return vim.api.nvim_buf_get_name(0):find("^jdt:") and line_of("class ArrayList") > 0
  end)
  vim.cmd.edit(main)

  -- Build tasks
  answer = gradle and "run" or "compile"
  press(" rm")
  shows("build task", gradle and " a = b null" or "BUILD SUCCESS", finished)
  if gradle then -- the selected configuration is now the task: debug it
    vim.cmd.edit(main)
    buf = vim.api.nvim_get_current_buf()
    break_at("return message;")
    stale, count = nil, #stops + 1
    press("<F21>")
    wait_for("debug a build task", function()
      return #stops == count and frame() and frame().name == "App.greet"
    end, 60000)
    press("<F26>")
    wait_for("stop a build task", function()
      return dap.session() == nil
    end)
  end

  local litter = vim.fs.find({ ".project", ".classpath", ".settings" }, { path = ".", limit = 9 })
  check("no Eclipse files in the project", #litter == 0, litter)
  for _, n in ipairs(Snacks.notifier.get_history()) do
    check("no warnings", n.level ~= "error" and n.level ~= "warn", n.msg)
  end
  vim.cmd("qa!")
  check("quits", false)
end

vim.defer_fn(function()
  local ok, err = xpcall(test, debug.traceback)
  if not ok then
    check("test script", false, err)
  end
end, 300)

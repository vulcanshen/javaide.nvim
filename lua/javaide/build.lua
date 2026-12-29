-- The project's own Maven or Gradle: running tests and tasks the way the build is configured to.
local util = require("javaide.util")

local M = {}

local GRADLE = { "build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts" }
-- Makes a JVM connect to the debugger, which fills in the address
M.JDWP = "-agentlib:jdwp=transport=dt_socket,server=n,suspend=y,address=@ADDRESS@"

---@return "maven"|"gradle"
local function tool(root)
  for _, file in ipairs(GRADLE) do
    if vim.uv.fs_stat(root .. "/" .. file) then
      return "gradle"
    end
  end
  if vim.uv.fs_stat(root .. "/pom.xml") then
    return "maven"
  end
  error("This is not a Maven or Gradle project", 0)
end

local function program(root, wrapper, name)
  return vim.uv.fs_stat(root .. "/" .. wrapper) and root .. "/" .. wrapper or name
end

local function gradle(root, file, args, debug)
  local module = vim.fs.root(file, GRADLE) or root
  local init = vim.api.nvim_get_runtime_file("gradle/javaide.init.gradle", false)[1]
  local cmd = { program(root, "gradlew", "gradle"), "-p", module, "--console=plain", "--init-script", init }
  if debug then
    table.insert(cmd, "-Djavaide.debug=" .. M.JDWP)
  end
  return vim.list_extend(cmd, args)
end

local function maven(root, args, debug)
  local cmd = { program(root, "mvnw", "mvn"), "--no-transfer-progress" }
  if debug then
    vim.list_extend(cmd, { "-Dmaven.surefire.debug=" .. M.JDWP, "-Dspring-boot.run.jvmArguments=" .. M.JDWP })
  end
  return vim.list_extend(cmd, args)
end

--- The command for a test class, or one of its methods.
---@param test { file: string, class: string, method: string? }
function M.test(root, test, debug)
  if tool(root) == "gradle" then
    local filter = test.class .. (test.method and "." .. test.method or "")
    return gradle(root, test.file, { "test", "--tests", filter }, debug)
  end
  local filter = test.class .. (test.method and "#" .. test.method or "")
  -- The modules it depends on are built too, and have no such test
  local args = { "test", "-Dtest=" .. filter, "-Dsurefire.failIfNoSpecifiedTests=false", "-DfailIfNoTests=false" }
  local module = vim.fs.relpath(root, vim.fs.root(test.file, "pom.xml") or root)
  if module and module ~= "." then
    vim.list_extend(args, { "-pl", module, "-am" })
  end
  return maven(root, args, debug)
end

--- The command for a Gradle task of the module a file is in, or a Maven phase or goal.
---@param task { file: string, task: string }
function M.task(root, task, debug)
  if tool(root) == "gradle" then
    return gradle(root, task.file, { task.task }, debug)
  end
  if task.task:find(":") then -- a goal belongs to one module, a phase to the whole build
    return maven(root, { task.task, "-f", vim.fs.root(task.file, "pom.xml") .. "/pom.xml" }, debug)
  end
  return maven(root, { task.task }, debug)
end

--- Inside async: names of the tasks that can be run for a file.
---@return string[]
function M.tasks(root, file)
  if tool(root) == "gradle" then
    local names = {}
    for line in vim.gsplit(util.sh(gradle(root, file, { "-q", "tasks" })), "\n") do
      table.insert(names, line:match("^([%w_:-]+) %- "))
    end
    return names
  end
  local names = { "compile", "test", "package", "verify", "install", "clean" }
  local pom = table.concat(vim.fn.readfile(vim.fs.root(file, "pom.xml") .. "/pom.xml"), "\n")
  for plugin, goal in pairs({
    ["spring-boot-maven-plugin"] = "spring-boot:run",
    ["quarkus-maven-plugin"] = "quarkus:dev",
  }) do
    if pom:find(plugin, 1, true) then
      table.insert(names, 1, goal)
    end
  end
  return names
end

return M

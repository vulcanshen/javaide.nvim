-- Eclipse JDT Language Server: installing, starting, asking it about the project.
local util = require("javaide.util")
local jdk = require("javaide.jdk")

local M = {}

M.VERSION = "1.64.0"
M.JDK = 25 -- what this version of the server runs on, whatever its launcher script says

local DOWNLOADS = {
  ["jdtls.tar.gz"] = {
    url = "https://download.eclipse.org/jdtls/milestones/1.64.0/jdt-language-server-1.64.0-202612071418.tar.gz",
    sha256 = "3621cbc4649c676873676bfde8bcf07bf3ed08da19e04bd98ab8aff5debdf6fd",
  },
  ["lombok.jar"] = {
    url = "https://repo1.maven.org/maven2/org/projectlombok/lombok/1.18.48/lombok-1.18.48.jar",
    sha256 = "85477a4655ebb2c074a9099cfb749be454449fee564d4282610df1b85f7c508b",
  },
}

local dir = vim.fn.stdpath("data") .. "/javaide.nvim/jdtls-" .. M.VERSION
local installing = false
local ready = {} ---@type table<string, boolean> by project root

function M.installed()
  return vim.uv.fs_stat(dir) ~= nil
end

local function install()
  util.notify("Downloading the Java language server…")
  vim.fn.mkdir(vim.fs.dirname(dir), "p")
  local tmp = assert(vim.uv.fs_mkdtemp(dir .. "-XXXXXX"))
  for name, file in pairs(DOWNLOADS) do
    local path = tmp .. "/" .. name
    util.sh({ "curl", "-fsSL", "-o", path, file.url })
    local sum =
      util.sh(vim.fn.executable("sha256sum") == 1 and { "sha256sum", path } or { "shasum", "-a", "256", path })
    if sum:sub(1, 64) ~= file.sha256 then
      error("The download of " .. name .. " is damaged, nothing was installed", 0)
    end
  end
  util.sh({ "tar", "xzf", tmp .. "/jdtls.tar.gz", "-C", tmp })
  assert(vim.uv.fs_unlink(tmp .. "/jdtls.tar.gz"))
  util.put_in_place(tmp, dir)
end

--- The folder of the whole build: a module's parent project if it has one.
local function find_root(buf)
  local root = vim.fs.root(buf, { "settings.gradle", "settings.gradle.kts" })
    or vim.fs.root(buf, { "pom.xml", "build.gradle", "build.gradle.kts" })
    or vim.fs.dirname(vim.api.nvim_buf_get_name(buf))
  while vim.uv.fs_stat(vim.fs.dirname(root) .. "/pom.xml") do
    root = vim.fs.dirname(root)
  end
  return root
end

local function config(root)
  local jdks = jdk.all()
  local runtimes = {}
  for major, home in vim.spairs(jdks) do
    table.insert(runtimes, { name = major > 8 and "JavaSE-" .. major or "JavaSE-1." .. major, path = home })
  end
  local system = jit.os == "OSX" and "mac" or "linux"
  local arch = jit.arch == "arm64" and "_arm" or ""
  local gradle = vim.iter({ "settings.gradle", "settings.gradle.kts", "build.gradle", "build.gradle.kts" }):any(function(name)
    return vim.uv.fs_stat(root .. "/" .. name) ~= nil
  end)
  local workspace = vim.fs.basename(root) .. "-" .. vim.fn.sha256(root):sub(1, 8)

  return {
    name = "jdtls",
    root_dir = root,
    -- stylua: ignore
    cmd = {
      jdk.at_least(M.JDK) .. "/bin/java",
      "-Declipse.application=org.eclipse.jdt.ls.core.id1",
      "-Declipse.product=org.eclipse.jdt.ls.core.product",
      "-Dosgi.bundles.defaultStartLevel=4",
      "-Djava.import.generatesMetadataFilesAtProjectRoot=false", -- no .project, .classpath in the project
      "-javaagent:" .. dir .. "/lombok.jar",
      "-Xmx2g",
      "--add-modules=ALL-SYSTEM",
      "--add-opens", "java.base/java.util=ALL-UNNAMED",
      "--add-opens", "java.base/java.lang=ALL-UNNAMED",
      "-jar", vim.fn.glob(dir .. "/plugins/org.eclipse.equinox.launcher_*.jar"),
      "-configuration", dir .. "/config_" .. system .. arch,
      "-data", vim.fn.stdpath("cache") .. "/javaide.nvim/workspaces/" .. workspace,
    },
    capabilities = require("blink.cmp").get_lsp_capabilities(),
    settings = {
      java = {
        configuration = { runtimes = runtimes, updateBuildConfiguration = "automatic" },
        settings = gradle and { url = vim.api.nvim_get_runtime_file("gradle/jdtls.prefs", false)[1] } or nil,
        -- Gradle rarely supports the newest JDK, which the server itself runs on
        import = { gradle = { java = { home = vim.env.JAVA_HOME } } },
      },
    },
    handlers = {
      ["language/status"] = function(_, status) -- nvim-jdtls passes no ctx
        if status.type == "ServiceReady" then
          ready[root] = true
          util.notify("Java project ready")
        end
      end,
    },
    on_exit = function()
      ready[root] = nil
    end,
  }
end

--- Attaches the language server to a Java buffer, installing it first if needed.
function M.attach(buf)
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" or name:find("^%a+://") or vim.bo[buf].buftype ~= "" or installing then
    return
  end
  if not jdk.at_least(M.JDK) then
    util.notify(("Java support needs JDK %d or newer, see :checkhealth javaide"):format(M.JDK), vim.log.levels.WARN)
    return
  end
  if M.installed() then
    require("jdtls").start_or_attach(config(find_root(buf)), nil, { bufnr = buf })
    return
  end
  installing = true
  util.async(function()
    local ok, err = pcall(install)
    installing = false
    if not ok then
      error(err, 0)
    end
    for _, open in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(open) and vim.bo[open].filetype == "java" then
        M.attach(open)
      end
    end
  end)
end

--- Inside async: the language server of the current project, once it has read the build files.
---@return vim.lsp.Client
function M.client()
  local client = vim.lsp.get_clients({ name = "jdtls", bufnr = 0 })[1] or vim.lsp.get_clients({ name = "jdtls" })[1]
  if not client then
    error("Open a Java file of the project first", 0)
  end
  if not ready[client.root_dir] then
    util.notify("Waiting for the Java project to load…")
    util.await(function(done)
      local timer = assert(vim.uv.new_timer())
      timer:start(200, 200, function()
        if ready[client.root_dir] or client:is_stopped() then
          timer:close()
          done()
        end
      end)
    end)
    if client:is_stopped() then
      error("The Java language server stopped, see :LspLog", 0)
    end
  end
  return client
end

--- Inside async.
function M.request(client, method, params)
  local err, result = util.await(function(done)
    client:request(method, params, done, 0)
  end)
  if err then
    error(err.message, 0)
  end
  return result
end

--- Inside async.
function M.command(client, command, ...)
  return M.request(client, "workspace/executeCommand", { command = command, arguments = { ... } })
end

return M

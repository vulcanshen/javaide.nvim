local M = {}

function M.check()
  local health, server, jdk = vim.health, require("javaide.server"), require("javaide.jdk")
  health.start("javaide.nvim")
  if jdk.at_least(server.JDK) then
    health.ok("JDK for the language server: " .. jdk.at_least(server.JDK))
  else
    health.error(
      ("JDK %d or newer not found"):format(server.JDK),
      "Install one, your projects can keep using an older JDK"
    )
  end
  for major, home in vim.spairs(jdk.all()) do
    health.info(("JDK %d for projects: %s"):format(major, home))
  end
  for _, tool in ipairs({ "curl", "tar", "rg" }) do
    if vim.fn.executable(tool) == 1 then
      health.ok(tool)
    else
      health.error(tool .. " not found")
    end
  end
  if server.installed() then
    health.ok("Eclipse JDT Language Server " .. server.VERSION)
  else
    health.info("The language server is downloaded when you first open a Java file")
  end
end

return M

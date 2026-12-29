local M = {}

local PLACES = {
  "~/.sdkman/candidates/java/*",
  "~/Library/Java/JavaVirtualMachines/*/Contents/Home",
  "/Library/Java/JavaVirtualMachines/*/Contents/Home",
  "/opt/homebrew/opt/openjdk*/libexec/openjdk.jdk/Contents/Home",
  "/usr/local/opt/openjdk*/libexec/openjdk.jdk/Contents/Home", -- Homebrew on Intel
  "/usr/lib/jvm/*",
}

--- Installed JDKs by major version. JAVA_HOME wins over others of the same version.
---@return table<integer, string>
function M.all()
  local homes = { vim.env.JAVA_HOME }
  for _, place in ipairs(PLACES) do
    vim.list_extend(homes, vim.fn.glob(place, true, true))
  end
  local found = {}
  for _, home in ipairs(homes) do
    local file = io.open(home .. "/release")
    if file and vim.uv.fs_stat(home .. "/bin/javac") then
      local version = file:read("*a"):match([[JAVA_VERSION="([%d.]+)]]) or ""
      local major = tonumber(version:match("^1%.(%d+)") or version:match("^%d+"))
      if major and not found[major] then
        found[major] = home
      end
    end
    if file then
      file:close()
    end
  end
  return found
end

--- The oldest JDK that is new enough: the closest to what the caller was tested with.
function M.at_least(major)
  for version, home in vim.spairs(M.all()) do
    if version >= major then
      return home
    end
  end
end

return M

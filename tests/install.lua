-- Opening a Java file installs the language server.
local file = vim.fn.tempname() .. "/A.java"
vim.fn.mkdir(vim.fs.dirname(file), "p")
vim.fn.writefile({ "class A {}" }, file)
vim.cmd.edit(file)
local ok = vim.wait(90000, function()
  return require("javaide.server").installed()
end, 100)
io.write(ok and "ok   language server installed\n" or "FAIL language server installed\n" .. vim.fn.execute("messages"))

-- LazyVim's own downloads have to be there, too: the tests start three Neovims, which would all begin with them
local parsers = LazyVim.opts("nvim-treesitter").ensure_installed
local complete = vim.wait(180000, function()
  local installed = LazyVim.treesitter.get_installed(true)
  return vim.iter(parsers):all(function(parser)
    return installed[parser]
  end) and #vim.fn.glob(vim.fn.stdpath("data") .. "/lazy/blink.cmp/target/release/*fuzzy.{so,dylib}") > 0
end, 500)
io.write(complete and "ok   LazyVim installed\n" or "FAIL LazyVim installed\n")

-- Two Neovims installing at the same time: the second finds the folder there already
local path = vim.fn.tempname()
local function put(content)
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp)
  vim.fn.writefile({ content }, tmp .. "/file")
  require("javaide.util").put_in_place(tmp, path)
  return not vim.uv.fs_stat(tmp)
end
local both = put("first") and put("second") and vim.fn.readfile(path .. "/file")[1] == "first"
io.write(both and "ok   installing twice at the same time\n" or "FAIL installing twice at the same time\n")
vim.cmd(ok and complete and both and "qa!" or "cq")

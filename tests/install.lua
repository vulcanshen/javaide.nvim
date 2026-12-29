-- Opening a Java file installs the language server.
local file = vim.fn.tempname() .. "/A.java"
vim.fn.mkdir(vim.fs.dirname(file), "p")
vim.fn.writefile({ "class A {}" }, file)
vim.cmd.edit(file)
local ok = vim.wait(90000, function()
  return require("javaide.server").installed()
end, 100)
io.write(ok and "ok   language server installed\n" or "FAIL language server installed\n" .. vim.fn.execute("messages"))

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
vim.cmd(ok and both and "qa!" or "cq")

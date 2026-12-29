-- Read by lazy.nvim: installing javaide.nvim installs these too.
-- LazyVim extras cannot be imported from here, LazyVim is not loaded yet when this file is.
return {
  { "mfussenegger/nvim-dap", lazy = true },
  { "rcarriga/nvim-dap-ui", lazy = true, dependencies = { "nvim-neotest/nvim-nio" } },
  { "mfussenegger/nvim-jdtls", lazy = true },
  { "nvim-treesitter/nvim-treesitter", opts = { ensure_installed = { "java" } }, opts_extend = { "ensure_installed" } },
}

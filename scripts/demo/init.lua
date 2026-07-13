local source = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(source, ":p:h:h:h")
local snacks = vim.env.SNACKS_NVIM_PATH

assert(snacks and vim.fn.isdirectory(snacks) == 1, "SNACKS_NVIM_PATH must point to snacks.nvim")

vim.opt.runtimepath:prepend(root)
vim.opt.runtimepath:prepend(snacks)
vim.env.ACP_NVIM_DEMO_ROOT = root

vim.o.termguicolors = true
vim.o.number = true
vim.o.relativenumber = false
vim.o.signcolumn = "yes"
vim.o.laststatus = 3
vim.o.showmode = false
vim.o.cmdheight = 1
vim.o.updatetime = 100
vim.cmd.colorscheme("habamax")

require("snacks").setup({ picker = { enabled = true } })

require("acp_nvim").setup({
  harness = "opencode",
  idle_timeout = 0,
  mappings = {
    add_context = "ga",
    open_context = "gA",
  },
  ui = {
    context = {
      width = 0.94,
      height = 0.88,
      list_width = 0.38,
      instruction_height = 0.28,
    },
    transcript = {
      position = "float",
      width = 0.88,
      height = 0.82,
    },
  },
})

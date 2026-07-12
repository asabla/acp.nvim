local M = { namespace = vim.api.nvim_create_namespace("acp.nvim.views") }

local groups = {
  AcpNvimTitle = "Title",
  AcpNvimHelp = "Comment",
  AcpNvimMarker = "Special",
  AcpNvimSource = "DiagnosticInfo",
  AcpNvimStaged = "DiagnosticOk",
  AcpNvimUnstaged = "DiagnosticWarn",
  AcpNvimCode = "String",
  AcpNvimUser = "Function",
  AcpNvimAgent = "Identifier",
  AcpNvimStatus = "Comment",
  AcpNvimActive = "DiagnosticInfo",
  AcpNvimError = "DiagnosticError",
}

function M.setup()
  for name, link in pairs(groups) do vim.api.nvim_set_hl(0, name, { default = true, link = link }) end
end

function M.clear(buf)
  vim.api.nvim_buf_clear_namespace(buf, M.namespace, 0, -1)
end

function M.line(buf, line, group)
  vim.api.nvim_buf_add_highlight(buf, M.namespace, group, line - 1, 0, -1)
end

return M

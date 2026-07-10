local M = {}

local links = {
  AcpTitle = "Title",
  AcpHelp = "Comment",
  AcpMetadata = "Comment",
  AcpSection = "Directory",
  AcpReady = "DiagnosticOk",
  AcpPending = "DiagnosticWarn",
  AcpError = "DiagnosticError",
  AcpInstruction = "String",
  AcpLineNumber = "LineNr",
  AcpAdded = "DiffAdd",
  AcpChanged = "DiffChange",
  AcpDeleted = "DiffDelete",
}

function M.setup()
  for name, link in pairs(links) do vim.api.nvim_set_hl(0, name, { default = true, link = link }) end
end

function M.line(buf, namespace, line, group, start_col, end_col)
  pcall(vim.api.nvim_buf_add_highlight, buf, namespace, group, line, start_col or 0, end_col or -1)
end

return M

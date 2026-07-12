local M = { registered = false }

function M.register()
  if M.registered then return end
  M.registered = true
  vim.api.nvim_create_user_command("AcpContextAdd", function(opts) require("acp_nvim").add_context(0, opts.line1, opts.line2) end, { range = true, desc = "Add selected lines to ACP context" })
  vim.api.nvim_create_user_command("AcpContextAddInstruction", function(opts) require("acp_nvim").add_context_with_instruction(0, opts.line1, opts.line2) end, { range = true, desc = "Add selected lines with a local ACP instruction" })
  vim.api.nvim_create_user_command("AcpContextRemove", function(opts) require("acp_nvim").remove_context(0, opts.line1, opts.line2) end, { range = true, desc = "Remove ACP contexts intersecting these lines" })
  vim.api.nvim_create_user_command("AcpContext", function() require("acp_nvim").open_context() end, { desc = "Open ACP context" })
  vim.api.nvim_create_user_command("AcpSessions", function() require("acp_nvim").open_sessions() end, { desc = "Open ACP sessions" })
end

return M

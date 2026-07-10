local M = { registered = false }

local function complete_agents()
  local acp = require("acp_nvim")
  return require("acp_nvim.agents").names(acp.config)
end

function M.setup()
  if M.registered then return end
  M.registered = true
  vim.api.nvim_create_user_command("AcpStart", function(opts) require("acp_nvim").start(opts.args) end, {
    nargs = "?", complete = complete_agents, desc = "Start an ACP agent and create a session",
  })
  vim.api.nvim_create_user_command("AcpPrompt", function()
    vim.ui.input({ prompt = "ACP prompt: " }, function(input)
      if input ~= nil then require("acp_nvim").prompt(input) end
    end)
  end, { desc = "Send a text prompt to the active ACP session" })
  vim.api.nvim_create_user_command("AcpTranscript", function() require("acp_nvim").transcript() end, { desc = "Open the ACP transcript" })
  vim.api.nvim_create_user_command("AcpCancel", function() require("acp_nvim").cancel() end, { desc = "Cancel the active ACP prompt" })
  vim.api.nvim_create_user_command("AcpStatus", function() vim.notify(require("acp_nvim").status()) end, { desc = "Show ACP connection status" })
  vim.api.nvim_create_user_command("AcpStop", function() require("acp_nvim").stop() end, { desc = "Stop the active ACP agent" })
end

return M

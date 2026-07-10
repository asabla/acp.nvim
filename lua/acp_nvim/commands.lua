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
  vim.api.nvim_create_user_command("AcpAct", function(opts)
    require("acp_nvim").act_range(0, opts.line1, opts.line2)
  end, { range = true, desc = "Run an instruction against a code range" })
  vim.api.nvim_create_user_command("AcpQueue", function(opts)
    require("acp_nvim").queue_range(0, opts.line1, opts.line2)
  end, { range = true, desc = "Queue an instruction against a code range" })
  vim.api.nvim_create_user_command("AcpQueueOpen", function() require("acp_nvim").queue_open() end, { desc = "Open the ACP task queue" })
  vim.api.nvim_create_user_command("AcpQueueStart", function() require("acp_nvim").queue_start() end, { desc = "Start the ACP task queue" })
  vim.api.nvim_create_user_command("AcpQueuePause", function() require("acp_nvim").queue_pause() end, { desc = "Pause the ACP task queue" })
  vim.api.nvim_create_user_command("AcpQueueResume", function() require("acp_nvim").queue_resume() end, { desc = "Resume the ACP task queue" })
  vim.api.nvim_create_user_command("AcpQueueClear", function() require("acp_nvim").queue_clear() end, { desc = "Clear pending ACP tasks" })
  vim.api.nvim_create_user_command("AcpTaskCancel", function(opts) require("acp_nvim").task_cancel(opts.args) end, { nargs = "?", desc = "Cancel an ACP task" })
  vim.api.nvim_create_user_command("AcpTaskRetry", function(opts) require("acp_nvim").task_retry(opts.args) end, { nargs = "?", desc = "Retry an ACP task" })
  vim.api.nvim_create_user_command("AcpSessions", function() require("acp_nvim").sessions_open() end, { desc = "Search ACP sessions" })
  vim.api.nvim_create_user_command("AcpSessionNew", function(opts) require("acp_nvim").session_new(opts.args ~= "" and opts.args or nil) end, { nargs = "?", complete = complete_agents, desc = "Create a new ACP session" })
  vim.api.nvim_create_user_command("AcpSessionLoad", function() require("acp_nvim").session_load() end, { desc = "Load an indexed ACP session" })
  vim.api.nvim_create_user_command("AcpSessionResume", function() require("acp_nvim").session_resume() end, { desc = "Resume an indexed ACP session" })
  vim.api.nvim_create_user_command("AcpSessionDeleteLocal", function() require("acp_nvim").session_delete_local() end, { desc = "Delete a local ACP session entry" })
  vim.api.nvim_create_user_command("AcpReview", function() require("acp_nvim").review_open("latest") end, { desc = "Review the latest ACP task changes" })
  vim.api.nvim_create_user_command("AcpReviewTask", function(opts) require("acp_nvim").review_open("task", opts.args) end, { nargs = "?", desc = "Review one ACP task" })
  vim.api.nvim_create_user_command("AcpReviewQueue", function() require("acp_nvim").review_open("queue") end, { desc = "Review all ACP queue change records" })
  local group = vim.api.nvim_create_augroup("acp_nvim_tasks", { clear = true })
  vim.api.nvim_create_autocmd("BufReadPost", { group = group, callback = function(args)
    local acp = require("acp_nvim")
    if acp.state.task_controller then acp.state.task_controller:restore_all(args.buf) end
  end })
end

return M

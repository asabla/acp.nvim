local M = { buffer = nil, window = nil, request = nil }

local function close()
  if M.window and vim.api.nvim_win_is_valid(M.window) then vim.api.nvim_win_close(M.window, true) end
  M.window = nil
end

local function value(value)
  if type(value) == "table" then return vim.inspect(value) end
  return tostring(value or "unknown")
end

function M.open(request, actions)
  if not M.buffer or not vim.api.nvim_buf_is_valid(M.buffer) then
    M.buffer = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(M.buffer, "acp://permission")
    vim.bo[M.buffer].buftype, vim.bo[M.buffer].bufhidden, vim.bo[M.buffer].swapfile = "nofile", "wipe", false
    vim.bo[M.buffer].filetype = "acp-permission"
  end
  M.request = request
  local lines = {
    "ACP Permission Request", "======================", "",
    "Agent: " .. value(request.agent),
    "Session: " .. value(request.session_id),
    "Tool: " .. value(request.tool_name),
    "Operation: " .. value(request.operation),
    "Command: " .. value(request.command),
    "Working directory: " .. value(request.cwd),
    "Affected files: " .. (#request.files > 0 and table.concat(request.files, ", ") or "unknown"),
    "Rationale: " .. value(request.rationale), "",
    (request.allow_once_available and "a allow once · s allow for session" or "allow unavailable (agent only offered a permanent choice)"),
    (request.deny_once_available and "d deny · c deny and cancel task" or "deny unavailable (agent only offered a permanent choice)"),
    "t open transcript",
  }
  vim.bo[M.buffer].modifiable = true
  vim.api.nvim_buf_set_lines(M.buffer, 0, -1, false, lines)
  vim.bo[M.buffer].modifiable = false
  if #vim.fn.win_findbuf(M.buffer) == 0 then
    vim.cmd("botright split")
    M.window = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(M.window, M.buffer)
    vim.api.nvim_win_set_height(M.window, math.min(#lines + 1, 14))
  else M.window = vim.fn.win_findbuf(M.buffer)[1]; vim.api.nvim_set_current_win(M.window) end
  local function map(lhs, action)
    vim.keymap.set("n", lhs, function() close(); action() end, { buffer = M.buffer, nowait = true, silent = true })
  end
  map("a", actions.allow_once); map("s", actions.allow_session); map("d", actions.deny); map("c", actions.deny_cancel)
  vim.keymap.set("n", "t", actions.transcript, { buffer = M.buffer, nowait = true, silent = true })
  return M.buffer
end

return M

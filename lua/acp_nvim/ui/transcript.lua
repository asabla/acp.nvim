local M = { buffer = nil, window = nil, transcript = nil }

local function entry_lines(entry)
  if entry.kind == "user" then return { "", "You:", entry.text }
  elseif entry.kind == "agent" then return vim.split(entry.text or "", "\n", { plain = true })
  elseif entry.kind == "thought" then return { "[thought] " .. (entry.text or "") }
  elseif entry.kind == "tool" then return { ("[tool%s] %s"):format(entry.status and ": " .. entry.status or "", entry.text or "Tool call") }
  elseif entry.kind == "plan" then
    local lines = { "[plan]" }
    for _, item in ipairs(entry.entries or {}) do
      lines[#lines + 1] = ("  - [%s] %s"):format(item.status or "pending", item.content or item.title or item.text or "")
    end
    return lines
  elseif entry.kind == "error" then return { "", "[error] " .. (entry.text or "Unknown error") }
  elseif entry.kind == "warning" then return { "", "[warning] " .. (entry.text or "Warning") }
  elseif entry.kind == "permission" then return { "", "[permission] " .. (entry.text or "Permission request") }
  elseif entry.kind == "complete" then return { "", "[complete] " .. (entry.text or "Prompt completed") }
  elseif entry.kind == "session" or entry.kind == "status" then return { "[" .. entry.kind .. "] " .. (entry.text or "") }
  end
  return {}
end

function M.render()
  if not M.buffer or not vim.api.nvim_buf_is_valid(M.buffer) or not M.transcript then return end
  local lines = { "ACP Transcript", "==============" }
  for _, entry in ipairs(M.transcript.entries) do vim.list_extend(lines, entry_lines(entry)) end
  vim.bo[M.buffer].modifiable = true
  vim.api.nvim_buf_set_lines(M.buffer, 0, -1, false, lines)
  vim.bo[M.buffer].modifiable = false
  for _, win in ipairs(vim.fn.win_findbuf(M.buffer)) do
    vim.api.nvim_win_set_cursor(win, { math.max(#lines, 1), 0 })
  end
end

function M.attach(transcript)
  M.transcript = transcript
  transcript:subscribe(function() vim.schedule(M.render) end)
end

function M.open()
  if not M.transcript then return nil, "transcript is not initialized" end
  if M.buffer and vim.api.nvim_buf_is_valid(M.buffer) then
    local wins = vim.fn.win_findbuf(M.buffer)
    if #wins > 0 then vim.api.nvim_set_current_win(wins[1]); M.window = wins[1]; return M.buffer end
  else
    M.buffer = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(M.buffer, "acp://transcript")
    vim.bo[M.buffer].buftype = "nofile"
    vim.bo[M.buffer].bufhidden = "hide"
    vim.bo[M.buffer].swapfile = false
    vim.bo[M.buffer].filetype = "acp-transcript"
  end
  vim.cmd("botright split")
  M.window = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(M.window, M.buffer)
  vim.api.nvim_win_set_height(M.window, math.min(16, math.max(8, math.floor(vim.o.lines * 0.3))))
  M.render()
  return M.buffer
end

return M

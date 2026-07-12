local M = {}

function M.render(state, session_id)
  local session = state.manager.sessions[session_id]
  local buf = state.session_bufs[session_id]
  if not session or not buf or not vim.api.nvim_buf_is_valid(buf) then return end
  local lines = { ("# ACP session %s [%s]"):format(session.id, session.status), "" }
  for _, event in ipairs(session.transcript.events) do
    if event.type == "user" then lines[#lines + 1] = "## You"
    elseif event.type == "agent" then lines[#lines + 1] = "## Agent"
    elseif event.type == "thought" then lines[#lines + 1] = "_Thinking_"
    else lines[#lines + 1] = ("[%s]"):format(event.type) end
    vim.list_extend(lines, vim.split(event.text or "", "\n", { plain = true })); lines[#lines + 1] = ""
  end
  local activity = session.transcript:activity()
  if activity then lines[#lines + 1] = "Currently: " .. activity
  elseif session.transcript.tool_count > 0 then lines[#lines + 1] = ("Tool calls: %d"):format(session.transcript.tool_count) end
  if #session.transcript.diff_order > 0 then
    lines[#lines + 1] = ""; lines[#lines + 1] = "## Changes"
    for _, path in ipairs(session.transcript.diff_order) do
      local diff = session.transcript.diffs[path]
      lines[#lines + 1] = "### " .. path
      local unified = vim.diff(diff.oldText or "", diff.newText or "", { result_type = "unified", ctxlen = 3 })
      vim.list_extend(lines, vim.split(unified, "\n", { plain = true, trimempty = true }))
    end
  end
  vim.bo[buf].modifiable = true; vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines); vim.bo[buf].modifiable = false
end

function M.open(state, session_id)
  local session = state.manager.sessions[session_id]
  if not session then return nil, "unknown session" end
  local buf = state.session_bufs[session_id]
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    buf = vim.api.nvim_create_buf(false, true); state.session_bufs[session_id] = buf
    vim.api.nvim_buf_set_name(buf, "acp://session/" .. session_id)
    vim.bo[buf].bufhidden = "hide"; vim.bo[buf].filetype = "acp-session"
    vim.keymap.set("n", "c", function() local ok, err = state.manager:cancel(session_id); if not ok then vim.notify(err, vim.log.levels.WARN) end end, { buffer = buf, desc = "Cancel active prompt" })
    vim.keymap.set("n", "p", function() state.present_permission(session_id) end, { buffer = buf, desc = "Answer pending permission" })
  end
  vim.api.nvim_set_current_buf(buf); M.render(state, session_id); return buf
end

return M

local Highlights = require("acp_nvim.highlights")
local SnacksUI = require("acp_nvim.ui.snacks")
local M = {}

function M.lines(state, session_id)
  local session = state.manager.sessions[session_id]
  if not session then return {} end
  local lines = { ("# ACP session %s [%s]"):format(session.id, session.status) }
  if session.cwd then lines[#lines + 1] = "# Workspace: " .. session.cwd end
  if session.connection_state then lines[#lines + 1] = "# Connection: " .. session.connection_state end
  if session.model then lines[#lines + 1] = "# Model: " .. session.model end
  local context, tokens = session.transcript.context, session.transcript.tokens
  if context then lines[#lines + 1] = ("# Context: %s / %s tokens"):format(context.used, context.size) end
  if tokens then
    lines[#lines + 1] = ("# Tokens: %s input, %s output, %s total"):format(tokens.input, tokens.output, tokens.total)
  end
  lines[#lines + 1] = ""
  if #(session.queue or {}) > 0 then lines[#lines + 1] = ("Queued messages: %d (q cancels the next)"):format(#session.queue); lines[#lines + 1] = "" end
  for _, event in ipairs(session.transcript.events) do
    if event.type == "user" or event.type == "agent" or event.type == "status" then
      lines[#lines + 1] = event.type == "user" and "## You" or (event.type == "agent" and "## Agent" or "## Status")
      vim.list_extend(lines, vim.split(event.text or "", "\n", { plain = true })); lines[#lines + 1] = ""
    end
  end
  if session.transcript.plan and #session.transcript.plan > 0 then
    lines[#lines + 1] = "## Plan"
    for _, entry in ipairs(session.transcript.plan) do lines[#lines + 1] = ("- [%s] %s"):format(entry.status or "pending", entry.content or entry.title or "") end
    lines[#lines + 1] = ""
  end
  local count = state.permissions and state.permissions[session_id]
  if count then lines[#lines + 1] = ("Permission required (%d pending) — press p to respond"):format(count) end
  local activity = session.transcript:activity()
  if activity then lines[#lines + 1] = "Currently: " .. activity
  elseif session.transcript.tool_count > 0 then lines[#lines + 1] = ("Tool calls: %d"):format(session.transcript.tool_count) end
  for _, id in ipairs(session.transcript.tool_order) do
    local tool = session.transcript.tools[id]
    if tool.status == "failed" then lines[#lines + 1] = "Failed: " .. tool.title end
  end
  if #session.transcript.diff_order > 0 then
    lines[#lines + 1] = ""; lines[#lines + 1] = "## Changes"
    for _, path in ipairs(session.transcript.diff_order) do
      local diff = session.transcript.diffs[path]
      lines[#lines + 1] = "### " .. path
      local unified = vim.diff(diff.oldText or "", diff.newText or "", { result_type = "unified", ctxlen = 3 })
      vim.list_extend(lines, vim.split(unified, "\n", { plain = true, trimempty = true }))
    end
  end
  return lines
end

function M.render(state, session_id)
  local buf = state.session_bufs[session_id]
  if not state.manager.sessions[session_id] or not buf or not vim.api.nvim_buf_is_valid(buf) then return end
  local lines = M.lines(state, session_id)
  vim.bo[buf].modifiable = true; vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines); vim.bo[buf].modifiable = false
  Highlights.setup(); Highlights.clear(buf)
  for index, line in ipairs(lines) do
    if index == 1 or line == "## Plan" or line == "## Changes" or line:match("^### ") then Highlights.line(buf, index, "AcpNvimTitle")
    elseif line:match("^# %a+:") then Highlights.line(buf, index, "AcpNvimHelp")
    elseif line == "## You" then Highlights.line(buf, index, "AcpNvimUser")
    elseif line == "## Agent" then Highlights.line(buf, index, "AcpNvimAgent")
    elseif line == "## Status" or line:match("^Tool calls:") then Highlights.line(buf, index, "AcpNvimStatus")
    elseif line:match("^Currently:") then Highlights.line(buf, index, "AcpNvimActive")
    elseif line:match("^Failed:") or line:match("^Permission required") then Highlights.line(buf, index, "AcpNvimError")
    elseif line:match("^%+") then Highlights.line(buf, index, "DiffAdd")
    elseif line:match("^%-") then Highlights.line(buf, index, "DiffDelete") end
  end
end

function M.open(state, session_id)
  local session = state.manager.sessions[session_id]
  if not session then return nil, "unknown session" end
  local snacks, dependency_error = SnacksUI.get()
  if not snacks then return nil, dependency_error end
  state.session_views = state.session_views or {}
  local existing_view = state.session_views[session_id]
  if existing_view and not existing_view.closed then
    existing_view:focus()
    M.render(state, session_id)
    return state.session_bufs[session_id]
  end
  local buf = state.session_bufs[session_id]
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    local existing = vim.fn.bufnr("acp://session/" .. session_id)
    if existing >= 0 then pcall(vim.api.nvim_buf_delete, existing, { force = true }) end
    buf = vim.api.nvim_create_buf(false, true); state.session_bufs[session_id] = buf
    vim.api.nvim_buf_set_name(buf, "acp://session/" .. session_id)
    vim.bo[buf].bufhidden = "hide"; vim.bo[buf].filetype = "acp-session"
    vim.keymap.set("n", "c", function() local ok, err = state.manager:cancel(session_id); if not ok then vim.notify(err, vim.log.levels.WARN) end end, { buffer = buf, desc = "Cancel active prompt" })
    vim.keymap.set("n", "q", function() local ok, err = state.manager:cancel_queued(session_id); if not ok then vim.notify(err, vim.log.levels.WARN) end end, { buffer = buf, desc = "Cancel next queued message" })
    vim.keymap.set("n", "p", function() state.present_permission(session_id) end, { buffer = buf, desc = "Answer pending permission" })
  end
  M.render(state, session_id)
  local ui = state.config.ui.transcript
  local view
  view = snacks.win({
    buf = buf,
    enter = true,
    position = ui.position,
    width = ui.width,
    height = ui.height,
    border = ui.position == "float" and "rounded" or "none",
    title = (" ACP session %s "):format(session_id),
    title_pos = "center",
    footer = " c cancel · q cancel queued · p permission ",
    footer_pos = "center",
    fixbuf = true,
    minimal = true,
    wo = { wrap = true, linebreak = true, breakindent = true },
    on_close = function()
      if state.session_views[session_id] == view then state.session_views[session_id] = nil end
    end,
  })
  state.session_views[session_id] = view
  return buf
end

return M

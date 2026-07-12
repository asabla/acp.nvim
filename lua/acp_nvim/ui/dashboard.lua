local M = {}

function M.render(state)
  local buf = state.dashboard_buf
  if not buf or not vim.api.nvim_buf_is_valid(buf) then return end
  local lines = { ("# ACP sessions — %s"):format(state.config.harness), "" }
  state.dashboard_lines = {}
  for _, id in ipairs(state.manager.order) do
    local session = state.manager.sessions[id]
    lines[#lines + 1] = ("%-12s %s"):format(session.status, id); state.dashboard_lines[#lines] = id
  end
  if #state.manager.order == 0 then lines[#lines + 1] = "(connected; no local sessions)" end
  vim.bo[buf].modifiable = true; vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines); vim.bo[buf].modifiable = false
end

function M.open(state)
  local buf = state.dashboard_buf
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    buf = vim.api.nvim_create_buf(false, true); state.dashboard_buf = buf
    vim.api.nvim_buf_set_name(buf, "acp://sessions"); vim.bo[buf].bufhidden = "hide"; vim.bo[buf].filetype = "acp-sessions"
    vim.keymap.set("n", "<CR>", function()
      local id = state.dashboard_lines[vim.api.nvim_win_get_cursor(0)[1]]
      if id then require("acp_nvim.ui.session").open(state, id) end
    end, { buffer = buf, desc = "Open ACP session" })
  end
  vim.api.nvim_set_current_buf(buf); M.render(state)
  state.manager:connect(function(err) if err then vim.notify(err, vim.log.levels.ERROR) else vim.schedule(function() M.render(state) end) end end)
  return buf
end

return M

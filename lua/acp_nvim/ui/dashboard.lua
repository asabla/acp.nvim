local Highlights = require("acp_nvim.highlights")
local M = {}

function M.render(state)
  local buf = state.dashboard_buf
  if not buf or not vim.api.nvim_buf_is_valid(buf) then return end
  local workspace = state.dashboard_workspace
  local lines = { ("# ACP sessions — %s"):format(state.config.harness), ("# Workspace: %s"):format(workspace or "unknown"), "" }
  state.dashboard_lines = {}
  local discovery = workspace and state.manager.discovery[workspace] or nil
  if discovery and discovery.status == "loading" then lines[#lines + 1] = "loading      Discovering sessions…" end
  for _, entry in ipairs(workspace and state.manager:entries(workspace) or {}) do
    lines[#lines + 1] = ("%-12s %s  %s"):format(entry.status, entry.id, entry.title or "")
    state.dashboard_lines[#lines] = entry.id
  end
  if discovery and discovery.status == "failed" then lines[#lines + 1] = "failed       " .. discovery.error
  elseif discovery and discovery.status == "unsupported" and #state.manager:entries(workspace) == 0 then lines[#lines + 1] = "(session discovery unsupported)"
  elseif discovery and discovery.status == "ready" and #state.manager:entries(workspace) == 0 then lines[#lines + 1] = "(no sessions reported for this workspace)" end
  vim.bo[buf].modifiable = true; vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines); vim.bo[buf].modifiable = false
  Highlights.setup(); Highlights.clear(buf); Highlights.line(buf, 1, "AcpNvimTitle")
  for index, line in ipairs(lines) do
    if line:match("^running") then Highlights.line(buf, index, "AcpNvimActive")
    elseif line:match("^idle") then Highlights.line(buf, index, "AcpNvimStaged")
    elseif line:match("^available") or line:match("^detached") then Highlights.line(buf, index, "AcpNvimUnstaged")
    elseif line:match("^failed") then Highlights.line(buf, index, "AcpNvimError") end
  end
end

function M.open(state, workspace)
  state.dashboard_workspace = workspace
  local buf = state.dashboard_buf
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    local existing = vim.fn.bufnr("acp://sessions")
    if existing >= 0 then pcall(vim.api.nvim_buf_delete, existing, { force = true }) end
    buf = vim.api.nvim_create_buf(false, true); state.dashboard_buf = buf
    vim.api.nvim_buf_set_name(buf, "acp://sessions"); vim.bo[buf].bufhidden = "hide"; vim.bo[buf].filetype = "acp-sessions"
    vim.keymap.set("n", "<CR>", function()
      local id = state.dashboard_lines[vim.api.nvim_win_get_cursor(0)[1]]
      if id and state.manager.sessions[id] then require("acp_nvim.ui.session").open(state, id)
      elseif id then state.manager:attach(id, state.dashboard_workspace, function(err)
        vim.schedule(function() if err then vim.notify(err, vim.log.levels.ERROR) else require("acp_nvim.ui.session").open(state, id) end end)
      end) end
    end, { buffer = buf, desc = "Open ACP session" })
  end
  vim.api.nvim_set_current_buf(buf); M.render(state)
  state.manager:discover(workspace, function(err) if err then vim.notify(err, vim.log.levels.ERROR) else vim.schedule(function() M.render(state) end) end end)
  return buf
end

return M

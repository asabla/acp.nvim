local M = {}

local function telescope()
  return require("acp_nvim.ui.telescope")
end

function M.open_context(state)
  if state.config.ui.backend == "telescope" then return telescope().open_context(state) end
  return require("acp_nvim.ui.context").open(state)
end

function M.open_sessions(state, workspace)
  if state.config.ui.backend == "telescope" then return telescope().open_sessions(state, workspace) end
  return require("acp_nvim.ui.dashboard").open(state, workspace)
end

function M.refresh_context(state)
  if state.config.ui.backend == "telescope" then return telescope().refresh_context(state) end
  return require("acp_nvim.ui.context").render(state, { skip_capture = true })
end

function M.refresh_sessions(state)
  if state.config.ui.backend == "telescope" then return telescope().refresh_sessions(state) end
  return require("acp_nvim.ui.dashboard").render(state)
end

return M

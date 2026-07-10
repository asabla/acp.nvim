local M = {}

function M.format(state)
  local connection = state.connection
  local session = state.sessions and state.sessions:active()
  if not connection then return "ACP: stopped; agent: none; session: none; prompt: idle" end
  return ("ACP: %s/%s; agent: %s; session: %s; prompt: %s"):format(
    connection.process_state,
    connection.initialization_state,
    connection.agent_name,
    session and session.id or "none",
    session and session.status or "idle"
  )
end

return M

local M = {}

function M.text(text)
  return { type = "text", text = text }
end

function M.prompt_params(session_id, text)
  return { sessionId = session_id, prompt = { M.text(text) } }
end

return M

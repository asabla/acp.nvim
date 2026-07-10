local session_id = "fake-session-1"
local pending_prompt = nil

local function send(message)
  io.stdout:write(vim.json.encode(message) .. "\n")
  io.stdout:flush()
end

local function response(id, result)
  send({ jsonrpc = "2.0", id = id, result = result })
end

for line in io.lines() do
  local ok, message = pcall(vim.json.decode, line)
  if ok and type(message) == "table" then
    if message.method == "initialize" then
      response(message.id, {
        protocolVersion = 1,
        agentCapabilities = { sessionCapabilities = { close = {} } },
        agentInfo = { name = "fake-acp", version = "1.0.0" },
        authMethods = {},
      })
    elseif message.method == "session/new" then
      response(message.id, { sessionId = session_id })
    elseif message.method == "session/prompt" then
      local text = message.params.prompt[1].text
      send({ jsonrpc = "2.0", method = "session/update", params = {
        sessionId = session_id,
        update = { sessionUpdate = "agent_message_chunk", content = { type = "text", text = "stream: " .. text } },
      } })
      send({ jsonrpc = "2.0", method = "session/update", params = {
        sessionId = session_id,
        update = { sessionUpdate = "plan", entries = { { status = "completed", content = "Fake plan" } } },
      } })
      if text == "wait" then pending_prompt = message.id
      else response(message.id, { stopReason = "end_turn" }) end
    elseif message.method == "session/cancel" and pending_prompt then
      response(pending_prompt, { stopReason = "cancelled" })
      pending_prompt = nil
    elseif message.method == "session/close" then
      response(message.id, {})
    elseif message.method == "test/exit" then
      os.exit(7)
    elseif message.id ~= nil then
      send({ jsonrpc = "2.0", id = message.id, error = { code = -32601, message = "method not found" } })
    end
  end
end

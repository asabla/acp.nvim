local function send(message)
  io.stdout:write(vim.json.encode(message) .. "\n")
  io.stdout:flush()
end

for line in io.lines() do
  local message = vim.json.decode(line)
  if message.method == "initialize" then
    send({
      jsonrpc = "2.0",
      id = message.id,
      result = {
        protocolVersion = 1,
        agentCapabilities = { loadSession = true },
        agentInfo = { name = "fake-acp", version = "1" },
      },
    })
  elseif message.method == "test/emit" then
    send({ jsonrpc = "2.0", method = "session/update", params = { sessionId = "s1", update = { sessionUpdate = "agent_message_chunk", content = { type = "text", text = "hello" } } } })
    send({ jsonrpc = "2.0", id = message.id, result = { ok = true } })
  elseif message.id then
    send({ jsonrpc = "2.0", id = message.id, error = { code = -32601, message = "method not found" } })
  end
end

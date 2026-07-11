local session_id = "fake-session-1"
local pending_prompt = nil
local current_model = "fake-fast"

local function config_options()
  return { {
    id = "model", name = "Model", category = "model", type = "select", currentValue = current_model,
    options = {
      { value = "fake-fast", name = "Fake Fast", description = "Fast fixture model" },
      { value = "fake-deep", name = "Fake Deep", description = "Deep fixture model" },
    },
  } }
end

local function send(message)
  io.stdout:write(vim.json.encode(message) .. "\n")
  io.stdout:flush()
end

local function response(id, result)
  send({ jsonrpc = "2.0", id = id, result = result == nil and vim.NIL or result })
end

for line in io.lines() do
  local ok, message = pcall(vim.json.decode, line)
  if ok and type(message) == "table" then
    if message.method == "initialize" then
      if vim.islist(message.params.clientCapabilities) then
        send({ jsonrpc = "2.0", id = message.id, error = { code = -32602, message = "Invalid params" } })
      else
        response(message.id, {
          protocolVersion = 1,
          agentCapabilities = { loadSession = true, sessionCapabilities = { close = {}, list = {}, resume = {} } },
          agentInfo = { name = "fake-acp", version = "1.0.0" },
          authMethods = {},
        })
      end
    elseif message.method == "session/new" then
      response(message.id, { sessionId = session_id, configOptions = config_options() })
    elseif message.method == "session/set_config_option" then
      if message.params.configId ~= "model" or (message.params.value ~= "fake-fast" and message.params.value ~= "fake-deep") then
        send({ jsonrpc = "2.0", id = message.id, error = { code = -32602, message = "invalid model" } })
      else
        current_model = message.params.value
        response(message.id, { configOptions = config_options() })
      end
    elseif message.method == "session/list" then
      response(message.id, { sessions = {
        { sessionId = "listed-session", cwd = message.params.cwd or vim.fn.getcwd(), title = "Listed fake session", updatedAt = "2026-01-02T03:04:05Z" },
      } })
    elseif message.method == "session/load" then
      local loaded = message.params.sessionId
      send({ jsonrpc = "2.0", method = "session/update", params = {
        sessionId = loaded, update = { sessionUpdate = "user_message_chunk", messageId = "load-user", content = { type = "text", text = "cached question" } },
      } })
      send({ jsonrpc = "2.0", method = "session/update", params = {
        sessionId = loaded, update = { sessionUpdate = "agent_message_chunk", messageId = "load-agent", content = { type = "text", text = "cached answer" } },
      } })
      response(message.id, { configOptions = config_options() })
    elseif message.method == "session/resume" then
      response(message.id, { configOptions = config_options() })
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
      else response(message.id, { stopReason = "end_turn", model = current_model }) end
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

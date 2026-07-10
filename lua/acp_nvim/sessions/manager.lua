local methods = require("acp_nvim.protocol.methods")
local types = require("acp_nvim.protocol.types")
local capabilities = require("acp_nvim.protocol.capabilities")

local Manager = {}
Manager.__index = Manager

function Manager.new(connection, transcript)
  return setmetatable({ connection = connection, transcript = transcript, sessions = {}, active_session_id = nil }, Manager)
end

function Manager:create(cwd, callback)
  if self.connection.initialization_state ~= "initialized" then return nil, "cannot create session before initialization" end
  local id, err = self.connection:request(methods.session_new, { cwd = cwd, mcpServers = {} }, function(rpc_error, result)
    if rpc_error then
      self.transcript:add("error", { text = "Session creation failed: " .. rpc_error.message })
      if callback then callback(rpc_error.message) end
      return
    end
    if type(result) ~= "table" or type(result.sessionId) ~= "string" then
      local message = "agent returned an invalid session/new response"
      self.transcript:add("error", { text = message })
      if callback then callback(message) end
      return
    end
    local session = { id = result.sessionId, cwd = cwd, status = "ready", prompt_request_id = nil, stop_reason = nil }
    self.sessions[session.id] = session
    self.active_session_id = session.id
    self.connection.active_sessions[session.id] = session
    self.transcript:add("session", { text = "Session started: " .. session.id })
    if callback then callback(nil, session) end
  end)
  return id, err
end

function Manager:active()
  return self.active_session_id and self.sessions[self.active_session_id] or nil
end

function Manager:prompt(text, callback)
  local session = self:active()
  if not session then return nil, "no active ACP session; run :AcpStart first" end
  if session.status == "prompting" or session.status == "cancelling" then return nil, "a prompt is already active" end
  if type(text) ~= "string" or text:match("^%s*$") then return nil, "prompt must not be empty" end
  session.status = "prompting"
  session.stop_reason = nil
  self.transcript:add("user", { text = text })
  local id, err = self.connection:request(methods.session_prompt, types.prompt_params(session.id, text), function(rpc_error, result)
    session.prompt_request_id = nil
    if rpc_error then
      session.status = "error"
      self.transcript:add("error", { text = "Prompt failed: " .. rpc_error.message })
      if callback then callback(rpc_error.message) end
      return
    end
    session.stop_reason = type(result) == "table" and result.stopReason or "completed"
    session.status = "ready"
    self.transcript:add("complete", { text = "Prompt finished: " .. tostring(session.stop_reason), stop_reason = session.stop_reason })
    if callback then callback(nil, result) end
  end, { timeout = 0 })
  if not id then session.status = "error"; return nil, err end
  session.prompt_request_id = id
  return id
end

function Manager:handle_update(params)
  local session = params and self.sessions[params.sessionId]
  if not session then return end
  local update = params.update or {}
  local kind = update.sessionUpdate
  local content = update.content or {}
  if kind == "agent_message_chunk" and content.type == "text" then
    self.transcript:add("agent", { text = content.text or "", message_id = update.messageId })
  elseif kind == "tool_call" or kind == "tool_call_update" then
    self.transcript:add("tool", { text = update.title or update.name or update.toolCallId or "Tool call", status = update.status, raw = update })
  elseif kind == "plan" then
    self.transcript:add("plan", { entries = update.entries or {}, raw = update })
  elseif kind == "agent_thought_chunk" and content.type == "text" then
    self.transcript:add("thought", { text = content.text or "" })
  end
end

function Manager:cancel()
  local session = self:active()
  if not session then return nil, "no active ACP session" end
  if session.status ~= "prompting" then return nil, "no prompt is currently running" end
  local ok, err = self.connection:notify(methods.session_cancel, { sessionId = session.id })
  if not ok then return nil, err end
  session.status = "cancelling"
  self.transcript:add("status", { text = "Cancellation requested" })
  return true
end

function Manager:close(callback)
  local session = self:active()
  if not session then return nil, "no active ACP session" end
  local function local_close()
    self.connection.active_sessions[session.id] = nil
    self.sessions[session.id] = nil
    self.active_session_id = nil
    session.status = "closed"
    if callback then callback(nil) end
  end
  if capabilities.supports(self.connection.agent_capabilities, "sessionCapabilities.close") then
    return self.connection:request(methods.session_close, { sessionId = session.id }, function(err)
      if err then if callback then callback(err.message) end; return end
      local_close()
    end)
  end
  local_close()
  return true
end

function Manager:on_connection_exit(data)
  for _, session in pairs(self.sessions) do
    if session.status ~= "closed" then session.status = "disconnected" end
  end
  self.transcript:add("status", { text = ("Agent exited (code %d)"):format(data.code) })
end

return Manager

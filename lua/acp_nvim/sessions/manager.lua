local methods = require("acp_nvim.protocol.methods")
local types = require("acp_nvim.protocol.types")
local capabilities = require("acp_nvim.protocol.capabilities")

local Manager = {}
Manager.__index = Manager

function Manager.new(connection, transcript, opts)
  opts = opts or {}
  return setmetatable({
    connection = connection, transcript = transcript, sessions = {}, active_session_id = nil,
    provider = opts.provider or connection.agent_name, index = opts.index,
    on_session_end = opts.on_session_end,
  }, Manager)
end

local function now() return os.date("!%Y-%m-%dT%H:%M:%SZ") end

function Manager:_index(session, values)
  if not self.index then return end
  values = values or {}
  values.provider, values.session_id = self.provider, session.id
  values.cwd = values.cwd or session.cwd
  values.status = values.status or session.status
  self.index:upsert(values)
end

function Manager:_cache(session_id)
  if self.index then self.index:cache_transcript(self.provider, session_id, self.transcript:events_for(session_id)) end
end

function Manager:_activate(session_id, cwd, status)
  local session = self.sessions[session_id] or {
    id = session_id, cwd = cwd, prompt_request_id = nil, stop_reason = nil, created_at = now(),
  }
  session.cwd, session.status = cwd or session.cwd, status or "ready"
  self.sessions[session_id], self.active_session_id = session, session_id
  self.connection.active_sessions[session_id] = session
  return session
end

local function config_options(value)
  return type(value) == "table" and vim.islist(value) and vim.deepcopy(value) or {}
end

local function model_config(session)
  for _, option in ipairs(session and session.config_options or {}) do
    if option.category == "model" then return option end
  end
  for _, option in ipairs(session and session.config_options or {}) do
    if option.id == "model" then return option end
  end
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
    local session = self:_activate(result.sessionId, cwd, "ready")
    session.config_options = config_options(result.configOptions)
    self.transcript:add("session", { text = "Session started: " .. session.id, session_id = session.id })
    self:_index(session, { created_at = session.created_at, last_opened_at = now(), availability = "provider", source = "local" })
    if callback then callback(nil, session) end
  end)
  return id, err
end

function Manager:model_options()
  local session = self:active()
  if not session then return nil, "no active ACP session" end
  local config = model_config(session)
  if not config or config.type ~= "select" or type(config.options) ~= "table" then
    return nil, "agent does not expose a selectable model for this session"
  end
  local options = {}
  for _, option in ipairs(config.options) do
    if type(option.value) == "string" and type(option.name) == "string" then
      options[#options + 1] = {
        value = option.value, name = option.name, description = option.description,
        current = option.value == config.currentValue,
      }
    end
  end
  if #options == 0 then return nil, "agent exposed an empty model list for this session" end
  return options
end

function Manager:set_model(value, callback)
  local session = self:active()
  if not session then return nil, "no active ACP session" end
  local config = model_config(session)
  if not config or config.type ~= "select" or type(config.options) ~= "table" then
    return nil, "agent does not expose a selectable model for this session"
  end
  local known = false
  for _, option in ipairs(config.options) do
    if option.value == value then known = true; break end
  end
  if not known then return nil, ("agent does not offer model %q for this session"):format(tostring(value)) end
  if config.currentValue == value then
    if callback then callback(nil, session.config_options) end
    return true
  end
  return self.connection:request(methods.session_set_config_option, {
    sessionId = session.id, configId = config.id, value = value,
  }, function(rpc_error, result)
    if rpc_error then if callback then callback(rpc_error.message) end; return end
    if type(result) ~= "table" or type(result.configOptions) ~= "table" or not vim.islist(result.configOptions) then
      if callback then callback("agent returned an invalid session/set_config_option response") end
      return
    end
    session.config_options = config_options(result.configOptions)
    if callback then callback(nil, session.config_options) end
  end)
end

function Manager:list(opts, callback)
  opts = opts or {}
  if not capabilities.supports(self.connection.agent_capabilities, "sessionCapabilities.list") then
    return nil, "agent does not advertise session/list; local indexed sessions are still available via :AcpSessions"
  end
  local sessions = {}
  local function page(cursor)
    local params = {}
    if opts.cwd then params.cwd = opts.cwd end
    if cursor then params.cursor = cursor end
    self.connection:request(methods.session_list, params, function(err, result)
      if err then callback(err.message); return end
      if type(result) ~= "table" or type(result.sessions) ~= "table" then callback("agent returned an invalid session/list response"); return end
      vim.list_extend(sessions, result.sessions)
      if result.nextCursor then page(result.nextCursor) else
        local merged = self.index and self.index:merge_provider(self.provider, sessions) or sessions
        callback(nil, merged)
      end
    end)
  end
  page(opts.cursor)
  return true
end

function Manager:load(session_id, cwd, callback)
  if not self.connection.agent_capabilities.loadSession then
    return nil, "agent does not advertise session/load; open the cached transcript or start a new session instead"
  end
  local session = self:_activate(session_id, cwd, "loading")
  if self.index then
    local cached = self.index:cached_transcript(self.provider, session_id)
    if type(cached) == "table" then self.transcript:restore(cached) end
  end
  local id, err = self.connection:request(methods.session_load, { sessionId = session_id, cwd = cwd, mcpServers = {} }, function(rpc_error, result)
    if rpc_error then session.status = "error"; if callback then callback(rpc_error.message) end; return end
    if type(result) == "table" and result.configOptions ~= nil then session.config_options = config_options(result.configOptions) end
    session.status = "ready"
    self:_index(session, { last_opened_at = now(), availability = "provider", status = "ready" })
    self:_cache(session_id)
    if callback then callback(nil, session) end
  end, { timeout = 0 })
  return id, err
end

function Manager:resume(session_id, cwd, callback)
  if not capabilities.supports(self.connection.agent_capabilities, "sessionCapabilities.resume") then
    return nil, "agent does not advertise session/resume; use session/load when supported, or open the cached transcript"
  end
  local session = self:_activate(session_id, cwd, "resuming")
  local id, err = self.connection:request(methods.session_resume, { sessionId = session_id, cwd = cwd, mcpServers = {} }, function(rpc_error, result)
    if rpc_error then session.status = "error"; if callback then callback(rpc_error.message) end; return end
    if type(result) == "table" and result.configOptions ~= nil then session.config_options = config_options(result.configOptions) end
    session.status = "ready"
    self:_index(session, { last_opened_at = now(), availability = "provider", status = "ready" })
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
  self.transcript:add("user", { text = text, session_id = session.id })
  local id, err = self.connection:request(methods.session_prompt, types.prompt_params(session.id, text), function(rpc_error, result)
    session.prompt_request_id = nil
    if rpc_error then
      session.status = "error"
      self.transcript:add("error", { text = "Prompt failed: " .. rpc_error.message, session_id = session.id })
      self:_index(session, { updated_at = now(), status = "error" }); self:_cache(session.id)
      if callback then callback(rpc_error.message) end
      return
    end
    session.stop_reason = type(result) == "table" and result.stopReason or "completed"
    session.status = "ready"
    self.transcript:add("complete", { text = "Prompt finished: " .. tostring(session.stop_reason), stop_reason = session.stop_reason, session_id = session.id })
    self:_index(session, { updated_at = now(), status = "ready" }); self:_cache(session.id)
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
  if kind == "user_message_chunk" and content.type == "text" then
    self.transcript:add("user", { text = content.text or "", message_id = update.messageId, session_id = params.sessionId })
  elseif kind == "agent_message_chunk" and content.type == "text" then
    self.transcript:add("agent", { text = content.text or "", message_id = update.messageId, session_id = params.sessionId })
  elseif kind == "tool_call" or kind == "tool_call_update" then
    self.transcript:add("tool", { text = update.title or update.name or update.toolCallId or "Tool call", status = update.status, raw = update, tool_call_id = update.toolCallId, session_id = params.sessionId })
  elseif kind == "plan" then
    self.transcript:add("plan", { entries = update.entries or {}, raw = update, event_id = update.messageId, session_id = params.sessionId })
  elseif kind == "agent_thought_chunk" and content.type == "text" then
    self.transcript:add("thought", { text = content.text or "", message_id = update.messageId, session_id = params.sessionId })
  elseif kind == "session_info_update" then
    local session = self.sessions[params.sessionId]
    if session then
      session.title = update.title ~= vim.NIL and update.title or session.title
      self:_index(session, { title = session.title, updated_at = update.updatedAt ~= vim.NIL and update.updatedAt or now() })
    end
  elseif kind == "config_option_update" then
    session.config_options = config_options(update.configOptions)
  end
  self:_cache(params.sessionId)
end

function Manager:cancel()
  local session = self:active()
  if not session then return nil, "no active ACP session" end
  if session.status ~= "prompting" then return nil, "no prompt is currently running" end
  local ok, err = self.connection:notify(methods.session_cancel, { sessionId = session.id })
  if not ok then return nil, err end
  session.status = "cancelling"
  self.transcript:add("status", { text = "Cancellation requested", session_id = session.id })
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
    if self.on_session_end then self.on_session_end(session.id) end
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

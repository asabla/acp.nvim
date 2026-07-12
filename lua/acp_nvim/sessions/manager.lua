local Client = require("acp_nvim.protocol.client")
local Harnesses = require("acp_nvim.harnesses")
local Transcript = require("acp_nvim.sessions.transcript")

local Manager = {}
Manager.__index = Manager

function Manager.new(config, opts)
  opts = opts or {}
  return setmetatable({
    config = config, cwd = opts.cwd or vim.fn.getcwd(), client_factory = opts.client_factory,
    client = nil, connecting = false, waiters = {}, sessions = {}, order = {}, reuse_id = nil,
    discovered = {}, discovered_order = {}, next_message_id = 1,
    on_change = opts.on_change, on_permission = opts.on_permission, on_diff = opts.on_diff, idle_timer = nil,
  }, Manager)
end

function Manager:_changed() if self.on_change then self.on_change(self) end end

function Manager:_touch()
  if self.idle_timer then self.idle_timer:stop(); self.idle_timer:close(); self.idle_timer = nil end
end

function Manager:_schedule_idle()
  self:_touch()
  if self.config.idle_timeout == 0 or not self.client then return end
  for _, session in pairs(self.sessions) do if session.status == "running" or #session.queue > 0 then return end end
  self.idle_timer = vim.uv.new_timer()
  self.idle_timer:start(self.config.idle_timeout, 0, vim.schedule_wrap(function()
    self.idle_timer = nil
    if self.client then self.client:stop(); self.client = nil; self.reuse_id = nil; self:_changed() end
  end))
end

function Manager:_ensure_client(callback)
  self:_touch()
  if self.client and self.client.state == "ready" then return callback() end
  self.waiters[#self.waiters + 1] = callback
  if self.connecting then return end
  self.connecting = true
  local definition = assert(Harnesses.get(self.config.harness))
  local options = {
    command = definition.command, cwd = self.cwd, timeout = self.config.request_timeout,
    on_update = function(params) self:_update(params) end,
    on_permission = function(params, reply)
      if self.on_permission then self.on_permission(params, reply) else reply({ outcome = { outcome = "cancelled" } }) end
    end,
    on_state = function() self:_changed() end,
  }
  self.client = self.client_factory and self.client_factory(options) or Client.new(options)
  local ok, immediate_error = self.client:start(function(err)
    self.connecting = false
    local waiters = self.waiters; self.waiters = {}
    for _, waiter in ipairs(waiters) do waiter(err) end
  end)
  if not ok then
    self.connecting = false; self.client = nil
    local waiters = self.waiters; self.waiters = {}
    for _, waiter in ipairs(waiters) do waiter(immediate_error) end
  end
end

function Manager:_new_session(callback)
  self.client:request("session/new", { cwd = self.cwd, mcpServers = {} }, function(err, result)
    if err then return callback(err.message) end
    if not result or not result.sessionId then return callback("harness returned no session id") end
    local session = { id = result.sessionId, status = "idle", queue = {}, transcript = Transcript.new(), config_options = result.configOptions or {} }
    self.sessions[session.id] = session; self.order[#self.order + 1] = session.id
    local model_option
    for _, option in ipairs(session.config_options) do
      if option.category == "model" or option.id == "model" then model_option = option.id; break end
    end
    local function ready(model_error)
      if model_error then return callback(model_error) end
      self:_changed(); callback(nil, session)
    end
    if self.config.model and model_option then
      self.client:request("session/set_config_option", { sessionId = session.id, configId = model_option, value = self.config.model }, function(set_error)
        ready(set_error and set_error.message)
      end)
    elseif self.config.model and not model_option then
      ready("configured model cannot be applied because the harness did not advertise a model option")
    else ready() end
  end)
end

function Manager:_dispatch(session)
  if session.status == "running" or #session.queue == 0 then return end
  local message = table.remove(session.queue, 1)
  session.active = message; session.status = "running"; session.transcript:add_user(message.instruction); self:_changed()
  self.client:request("session/prompt", {
    sessionId = session.id, prompt = { { type = "text", text = message.prompt } },
  }, function(err, result)
    message.error, message.result = err and err.message or nil, result
    session.status = err and "failed" or "idle"; session.active = nil; self:_changed()
    self:_dispatch(session); self:_schedule_idle()
  end, { timeout = 0 })
end

function Manager:enqueue(message, callback)
  self:_ensure_client(function(connection_error)
    if connection_error then return callback(connection_error) end
    local existing = self.config.session_policy == "reuse" and self.reuse_id and self.sessions[self.reuse_id]
    local function queued(err, session)
      if err then return callback(err) end
      if self.config.session_policy == "reuse" then self.reuse_id = session.id end
      local queued_message = vim.deepcopy(message)
      queued_message.id = self.next_message_id; self.next_message_id = self.next_message_id + 1
      session.queue[#session.queue + 1] = queued_message
      callback(nil, session.id, queued_message.id); self:_dispatch(session)
    end
    if existing then queued(nil, existing) else self:_new_session(queued) end
  end)
end

function Manager:connect(callback)
  self:_ensure_client(function(err) if not err then self:_schedule_idle() end; if callback then callback(err) end end)
end

function Manager:discover(callback)
  self:_ensure_client(function(connection_error)
    if connection_error then return callback(connection_error) end
    local session_capabilities = self.client.capabilities.sessionCapabilities
    if type(session_capabilities) ~= "table" or session_capabilities.list == nil then
      self.discovered, self.discovered_order = {}, {}; self:_changed(); self:_schedule_idle(); return callback(nil, {})
    end
    local found, order = {}, {}
    local function page(cursor)
      local params = { cwd = vim.fn.fnamemodify(self.cwd, ":p") }
      if cursor then params.cursor = cursor end
      self.client:request("session/list", params, function(err, result)
        if err then return callback(err.message) end
        for _, info in ipairs(result.sessions or {}) do
          if not found[info.sessionId] then order[#order + 1] = info.sessionId end
          found[info.sessionId] = info
        end
        if result.nextCursor then page(result.nextCursor)
        else self.discovered, self.discovered_order = found, order; self:_changed(); self:_schedule_idle(); callback(nil, found) end
      end)
    end
    page(nil)
  end)
end

function Manager:attach(session_id, callback)
  self:_ensure_client(function(connection_error)
    if connection_error then return callback(connection_error) end
    if self.sessions[session_id] then return callback(nil, self.sessions[session_id]) end
    if not self.client.capabilities.loadSession then return callback("harness does not support loading sessions") end
    local info = self.discovered[session_id]
    if not info then return callback("session is not in the discovered session list") end
    local session = { id = session_id, status = "loading", queue = {}, transcript = Transcript.new(), info = info }
    self.sessions[session_id] = session; self.order[#self.order + 1] = session_id; self:_changed()
    self.client:request("session/load", { sessionId = session_id, cwd = info.cwd or self.cwd, mcpServers = {} }, function(err, result)
      if err then
        self.sessions[session_id] = nil
        for index, id in ipairs(self.order) do if id == session_id then table.remove(self.order, index); break end end
        self:_changed(); return callback(err.message)
      end
      session.status = "idle"; session.config_options = result and result.configOptions or {}; self.reuse_id = session_id
      self:_changed(); self:_schedule_idle(); callback(nil, session)
    end, { timeout = 0 })
  end)
end

function Manager:_update(params)
  local session = self.sessions[params.sessionId]
  if session then
    session.transcript:update(params)
    for _, content in ipairs((params.update or {}).content or {}) do if content.type == "diff" and self.on_diff then self.on_diff(content) end end
    self:_changed()
  end
end

function Manager:cancel(session_id)
  local session = self.sessions[session_id]
  if not session then return nil, "unknown session" end
  if session.status ~= "running" then return nil, "session is not running" end
  return self.client:notify("session/cancel", { sessionId = session_id })
end

function Manager:cancel_queued(session_id, message_id)
  local session = self.sessions[session_id]
  if not session then return nil, "unknown session" end
  for index, message in ipairs(session.queue) do
    if message_id == nil or message.id == message_id then table.remove(session.queue, index); self:_changed(); self:_schedule_idle(); return true end
  end
  return nil, "session has no matching queued message"
end

function Manager:stop()
  self:_touch()
  if self.client then self.client:stop(); self.client = nil end
end

return Manager

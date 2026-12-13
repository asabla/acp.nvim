local Client = require("acp_nvim.protocol.client")
local Transcript = require("acp_nvim.sessions.transcript")
local Workspace = require("acp_nvim.workspace")

local Manager = {}
Manager.__index = Manager

function Manager.new(config, opts)
  opts = opts or {}
  local process_cwd = assert(Workspace.canonical(opts.cwd or vim.fn.getcwd()))
  return setmetatable({
    config = config, process_cwd = process_cwd, client_factory = opts.client_factory,
    client = nil, connecting = false, waiters = {}, sessions = {}, order = {},
    reuse = {}, creating = {}, configuring = {},
    discovered = {}, discovered_by_workspace = {}, discovery = {}, next_message_id = 1,
    on_change = opts.on_change, on_permission = opts.on_permission, on_diff = opts.on_diff, idle_timer = nil,
    clear_permissions = opts.clear_permissions,
  }, Manager)
end

function Manager:_changed() if self.on_change then self.on_change(self) end end

function Manager:_touch()
  if self.idle_timer then self.idle_timer:stop(); self.idle_timer:close(); self.idle_timer = nil end
end

function Manager:_detach_all(reason)
  if self.clear_permissions then self.clear_permissions() end
  local creating = self.creating
  self.creating, self.configuring = {}, {}
  for _, waiters in pairs(creating) do
    for _, waiter in ipairs(waiters) do waiter(reason or "connection closed while creating session") end
  end
  for _, session in pairs(self.sessions) do
    if session.connection_state == "attached" or session.connection_state == "attaching" then
      session.connection_state = "detached"
      if session.attach_waiters then
        session.attach_generation = (session.attach_generation or 0) + 1
        local waiters = session.attach_waiters
        session.attach_waiters = nil
        for _, waiter in ipairs(waiters) do
          waiter(reason or ("connection closed while reconnecting session %s"):format(session.id))
        end
      end
    end
  end
  self:_changed()
end

function Manager:_schedule_idle()
  self:_touch()
  if self.config.idle_timeout == 0 or not self.client or next(self.creating) or next(self.configuring) then return end
  for _, session in pairs(self.sessions) do if session.status == "running" or #session.queue > 0 then return end end
  self.idle_timer = vim.uv.new_timer()
  self.idle_timer:start(self.config.idle_timeout, 0, vim.schedule_wrap(function()
    self.idle_timer = nil
    if self.client then
      self:_detach_all()
      local client = self.client; self.client = nil; client:stop()
    end
  end))
end

function Manager:_ensure_client(callback)
  self:_touch()
  if self.client and self.client.state == "ready" then return callback() end
  self.waiters[#self.waiters + 1] = callback
  if self.connecting then return end
  self.connecting = true
  local client
  local options = {
    command = self.config.command, cwd = self.process_cwd, timeout = self.config.request_timeout,
    on_update = function(params) if client == self.client then self:_update(params) end end,
    on_permission = function(params, reply)
      local session = self.sessions[params.sessionId] or self.configuring[params.sessionId]
      if client == self.client and self.on_permission and not (session and session.cancelling) then
        self.on_permission(params, reply, session and session.cwd)
      else reply({ outcome = { outcome = "cancelled" } }) end
    end,
    on_state = function(state)
      if client ~= self.client then return end
      if state == "disconnected" or state == "failed" then
        self:_detach_all(("harness connection became %s while reconnecting"):format(state))
      else
        self:_changed()
      end
    end,
  }
  client = self.client_factory and self.client_factory(options) or Client.new(options)
  self.client = client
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

local function set_options(session, options)
  if type(options) ~= "table" then return end
  session.config_options, session.model = options, nil
  for _, option in ipairs(options) do
    if type(option) == "table" and (option.category == "model" or option.id == "model") then
      local value = option.currentValue
      if type(value) == "string" and value:find("%S") then session.model = value:gsub("%s+", " ") end
      return option.id
    end
  end
end

function Manager:_ensure_attached(session, callback, requested_method)
  if session.connection_state == "attached" then return callback() end
  session.attach_waiters = session.attach_waiters or {}
  session.attach_waiters[#session.attach_waiters + 1] = callback
  if session.connection_state == "attaching" then return end
  local generation = (session.attach_generation or 0) + 1
  session.attach_generation = generation
  session.connection_state = "attaching"; self:_changed()
  local capabilities = self.client.capabilities or {}
  local session_capabilities = capabilities.sessionCapabilities
  local method = requested_method
  if not method and type(session_capabilities) == "table" and session_capabilities.resume then method = "session/resume"
  elseif not method and capabilities.loadSession then method = "session/load" end
  if not method then
    session.connection_state = "detached"
    local waiters = session.attach_waiters; session.attach_waiters = nil
    local message = ("harness cannot reconnect session %s for %s because it supports neither session/resume nor session/load"):format(session.id, session.cwd)
    for _, waiter in ipairs(waiters) do waiter(message) end
    self:_changed(); return
  end
  if method == "session/load" then session.transcript:begin_replay() end
  self.client:request(method, { sessionId = session.id, cwd = session.cwd, mcpServers = {} }, function(err, result)
    if session.attach_generation ~= generation then return end
    if method == "session/load" then session.transcript:end_replay() end
    local waiters = session.attach_waiters or {}; session.attach_waiters = nil
    if err then
      session.connection_state = "detached"; session.last_error = err.message; self:_changed()
      for _, waiter in ipairs(waiters) do waiter(("failed to reconnect session %s with %s: %s"):format(session.id, method, err.message)) end
      return
    end
    session.connection_state = "attached"; session.status = "idle"; session.last_error = nil
    set_options(session, result and result.configOptions)
    self:_changed()
    for _, waiter in ipairs(waiters) do waiter(nil, method) end
  end, { timeout = 0 })
end

function Manager:_new_session(workspace, callback)
  local client = self.client
  client:request("session/new", { cwd = workspace, mcpServers = {} }, function(err, result)
    if err then return callback(err.message) end
    if client ~= self.client then return callback("connection closed while creating session") end
    if not result or not result.sessionId then return callback("harness returned no session id") end
    local session = {
      id = result.sessionId, cwd = workspace, status = "idle", connection_state = "attached",
      queue = {}, transcript = Transcript.new(),
    }
    local model_option = set_options(session, result.configOptions or {})
    local function ready(model_error)
      if model_error then return callback(model_error) end
      if client ~= self.client then return callback("connection closed while configuring session") end
      self.sessions[session.id] = session; self.order[#self.order + 1] = session.id
      self:_changed(); callback(nil, session)
    end
    if self.config.model and model_option then
      -- Collect updates during setup without making the session a send target yet.
      self.configuring[session.id] = session
      session.model = nil
      local params = { sessionId = session.id, configId = model_option, value = self.config.model }
      client:request("session/set_config_option", params, function(set_error, response)
        if self.configuring[session.id] ~= session then return callback("connection closed while configuring session") end
        self.configuring[session.id] = nil
        if not set_error then set_options(session, response and response.configOptions) end
        ready(set_error and set_error.message)
      end)
    elseif self.config.model and not model_option then
      ready("configured model cannot be applied because the harness did not advertise a model option")
    else ready() end
  end)
end

function Manager:_dispatch(session)
  if session.connection_state ~= "attached" or not self.client or self.client.state ~= "ready" then return end
  if session.status == "running" or #session.queue == 0 then return end
  local message = table.remove(session.queue, 1)
  session.active = message; session.status = "running"; session.transcript:add_user(message.instruction); self:_changed()
  self.client:request("session/prompt", {
    sessionId = session.id, prompt = { { type = "text", text = message.prompt } },
  }, function(err, result)
    message.error, message.result = err and err.message or nil, result
    session.transcript:set_usage(result and result.usage)
    if self.clear_permissions then self.clear_permissions(session.id) end
    session.cancelling = nil
    session.status = err and "failed" or "idle"; session.active = nil; self:_changed()
    if session.connection_state == "attached" then self:_dispatch(session) end
    self:_schedule_idle()
  end, { timeout = 0 })
end

function Manager:_enqueue_session(session, message, workspace, callback, explicit)
  self:_ensure_attached(session, function(attach_error)
    if attach_error then return callback(attach_error) end
    if self.config.session_policy == "reuse" and (explicit or not self.reuse[workspace]) then
      self.reuse[workspace] = session.id
    end
    local queued_message = vim.deepcopy(message)
    queued_message.workspace = workspace; queued_message.id = self.next_message_id
    self.next_message_id = self.next_message_id + 1
    session.queue[#session.queue + 1] = queued_message
    self:_changed(); callback(nil, session.id, queued_message.id); self:_dispatch(session)
  end)
end

function Manager:enqueue(message, callback)
  local workspace, workspace_error = Workspace.canonical(message.workspace or self.process_cwd)
  if not workspace then return callback(workspace_error) end
  self:_ensure_client(function(connection_error)
    if connection_error then return callback(connection_error) end
    local function enqueue(err, session)
      if err then return callback(err) end
      self:_enqueue_session(session, message, workspace, callback)
    end
    if self.config.session_policy == "new" then return self:_new_session(workspace, enqueue) end
    local existing = self.sessions[self.reuse[workspace]]
    if existing then return enqueue(nil, existing) end
    local waiters = self.creating[workspace]
    if waiters then waiters[#waiters + 1] = enqueue; return end
    waiters = { enqueue }
    self.creating[workspace] = waiters
    self:_new_session(workspace, function(err, session)
      if self.creating[workspace] ~= waiters then return end
      self.creating[workspace] = nil
      for _, waiter in ipairs(waiters) do waiter(err, session) end
      if err then self:_schedule_idle() end
    end)
  end)
end

function Manager:enqueue_to(session_id, message, callback)
  local workspace, workspace_error = Workspace.canonical(message.workspace or self.process_cwd)
  if not workspace then return callback(workspace_error) end
  local session, info = self.sessions[session_id], self.discovered[session_id]
  if not session and not info then
    return callback(("cannot send to session %s because it has not been discovered"):format(session_id))
  end
  local session_workspace = assert(Workspace.canonical((session and session.cwd) or info.cwd))
  if session_workspace ~= workspace then
    return callback(("cannot send context for %s to session %s in %s"):format(workspace, session_id, session_workspace))
  end
  self:_ensure_client(function(connection_error)
    if connection_error then return callback(connection_error) end
    if session then return self:_enqueue_session(session, message, workspace, callback, true) end
    self:attach(session_id, function(attach_error, attached)
      if attach_error then return callback(attach_error) end
      self:_enqueue_session(attached, message, workspace, callback, true)
    end)
  end)
end

function Manager:connect(callback)
  self:_ensure_client(function(err) if not err then self:_schedule_idle() end; if callback then callback(err) end end)
end

function Manager:discover(workspace, callback)
  if type(workspace) == "function" then callback, workspace = workspace, self.process_cwd end
  workspace = assert(Workspace.canonical(workspace or self.process_cwd))
  self.discovery[workspace] = { status = "loading" }; self:_changed()
  self:_ensure_client(function(connection_error)
    if connection_error then self.discovery[workspace] = { status = "failed", error = connection_error }; self:_changed(); return callback(connection_error) end
    local session_capabilities = self.client.capabilities.sessionCapabilities
    if type(session_capabilities) ~= "table" or not session_capabilities.list then
      self.discovered_by_workspace[workspace] = {}
      self.discovery[workspace] = { status = "unsupported" }; self:_changed(); self:_schedule_idle(); return callback(nil, {})
    end
    local found, order = {}, {}
    local function page(cursor)
      local params = vim.empty_dict()
      if cursor then params.cursor = cursor end
      self.client:request("session/list", params, function(err, result)
        if err then self.discovery[workspace] = { status = "failed", error = err.message }; self:_changed(); return callback(err.message) end
        for _, info in ipairs(result.sessions or {}) do
          if not found[info.sessionId] then order[#order + 1] = info.sessionId end
          info.workspace = Workspace.canonical(info.cwd or workspace) or workspace
          found[info.sessionId], self.discovered[info.sessionId] = info, info
        end
        if result.nextCursor then page(result.nextCursor)
        else
          self.discovered_by_workspace[workspace] = order; self.discovery[workspace] = { status = "ready" }
          self:_changed(); self:_schedule_idle(); callback(nil, found)
        end
      end)
    end
    page(nil)
  end)
end

function Manager:entries(workspace)
  workspace = assert(Workspace.canonical(workspace or self.process_cwd))
  local entries, included = {}, {}
  for _, id in ipairs(self.order) do
    local session = self.sessions[id]
    if session and session.cwd == workspace then
      entries[#entries + 1] = { id = id, status = session.connection_state == "detached" and "detached" or session.status, session = session }
      included[id] = true
    end
  end
  for _, id in ipairs(self.discovered_by_workspace[workspace] or {}) do
    if not included[id] then
      local session = self.sessions[id]
      if session then
        entries[#entries + 1] = {
          id = id,
          status = session.connection_state == "detached" and "detached" or session.status,
          session = session,
        }
      else
        local info = self.discovered[id]
        entries[#entries + 1] = { id = id, status = "available", title = info and info.title, info = info }
      end
    end
  end
  return entries
end

function Manager:attach(session_id, workspace, callback)
  if type(workspace) == "function" then callback, workspace = workspace, nil end
  local info = self.discovered[session_id]
  workspace = assert(Workspace.canonical((info and info.cwd) or workspace or self.process_cwd))
  self:_ensure_client(function(connection_error)
    if connection_error then return callback(connection_error) end
    if self.sessions[session_id] then return self:_ensure_attached(self.sessions[session_id], function(err) callback(err, self.sessions[session_id]) end) end
    if not self.client.capabilities.loadSession then return callback("harness does not support loading sessions") end
    if not info then return callback("session is not in the discovered session list") end
    local session = {
      id = session_id, cwd = workspace, status = "loading", connection_state = "detached",
      queue = {}, transcript = Transcript.new(), info = info,
    }
    self.sessions[session_id] = session; self.order[#self.order + 1] = session_id; self:_changed()
    self:_ensure_attached(session, function(err)
      if err then
        self.sessions[session_id] = nil
        for index, id in ipairs(self.order) do if id == session_id then table.remove(self.order, index); break end end
        self:_changed(); return callback(err)
      end
      if self.config.session_policy == "reuse" then self.reuse[workspace] = session_id end
      self:_changed(); self:_schedule_idle(); callback(nil, session)
    end, "session/load")
  end)
end

function Manager:_update(params)
  local session = self.sessions[params.sessionId] or self.configuring[params.sessionId]
  if session then
    if params.update and params.update.sessionUpdate == "config_option_update" then
      set_options(session, params.update.configOptions)
    else
      session.transcript:update(params)
    end
    if self.on_diff and not session.transcript.replay then
      for _, content in ipairs((params.update or {}).content or {}) do
        if content.type == "diff" then self.on_diff(content) end
      end
    end
    self:_changed()
  end
end

function Manager:cancel(session_id)
  local session = self.sessions[session_id]
  if not session then return nil, "unknown session" end
  if session.connection_state ~= "attached" then return nil, "session is detached" end
  if session.status ~= "running" then return nil, "session is not running" end
  local ok, err = self.client:notify("session/cancel", { sessionId = session_id })
  if ok then
    session.cancelling = true
    if self.clear_permissions then self.clear_permissions(session_id) end
  end
  return ok, err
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
  self:_detach_all()
  if self.client then local client = self.client; self.client = nil; client:stop() end
end

return Manager

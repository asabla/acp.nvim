local Process = require("acp_nvim.transport.process")
local JsonRpc = require("acp_nvim.transport.jsonrpc")
local capabilities = require("acp_nvim.protocol.capabilities")
local methods = require("acp_nvim.protocol.methods")

local Connection = {}
Connection.__index = Connection

function Connection.new(opts)
  return setmetatable({
    agent_name = assert(opts.agent_name),
    command = assert(opts.command),
    cwd = assert(opts.cwd),
    timeout = opts.timeout or 30000,
    process_state = "stopped",
    initialization_state = "uninitialized",
    protocol_version = nil,
    agent_capabilities = {},
    client_capabilities = capabilities.client(),
    agent_info = nil,
    active_sessions = {},
    pending_permission_requests = {},
    last_error = nil,
    on_event = opts.on_event,
    process = nil,
    rpc = nil,
    stop_timer = nil,
  }, Connection)
end

function Connection:_emit(kind, data)
  if self.on_event then self.on_event(kind, data or {}, self) end
end

function Connection:_fail(message, detail)
  self.last_error = detail and (message .. ": " .. tostring(detail)) or message
  self:_emit("error", { message = self.last_error })
end

function Connection:start(callback)
  if self.process_state ~= "stopped" then
    return nil, "connection is already " .. self.process_state
  end
  self.process_state = "starting"
  self.initialization_state = "uninitialized"
  self.process = Process.new({
    command = self.command,
    cwd = self.cwd,
    on_message = function(line) self.rpc:handle_line(line) end,
    on_stderr = function(data) self:_emit("stderr", { text = data }) end,
    on_exit = function(code, signal) self:_on_exit(code, signal) end,
  })
  self.rpc = JsonRpc.new({
    timeout = self.timeout,
    send = function(message) return self.process:write_json(message) end,
    on_error = function(message, detail) self:_fail(message, detail) end,
  })
  self.rpc:on_notification(methods.session_update, function(params)
    self:_emit("session_update", params or {})
  end)
  self.rpc:on_request(methods.request_permission, function(params, reply, message)
    self:_permission_request(params or {}, reply, message.id)
  end)
  local ok, err = self.process:start()
  if not ok then
    self.process_state = "stopped"
    self:_fail(err)
    if callback then callback(err) end
    return nil, err
  end
  self.process_state = "running"
  self.initialization_state = "initializing"
  self:_emit("state", {})
  self.rpc:request(methods.initialize, {
    protocolVersion = capabilities.protocol_version,
    clientCapabilities = self.client_capabilities,
    clientInfo = { name = "acp.nvim", title = "acp.nvim", version = "0.1.0" },
  }, function(rpc_error, result)
    if rpc_error then
      self.initialization_state = "failed"
      self:_fail("ACP initialization failed", rpc_error.message)
      if callback then callback(self.last_error) end
      return
    end
    if type(result) ~= "table" or type(result.protocolVersion) ~= "number" then
      self.initialization_state = "failed"
      self:_fail("agent returned an invalid initialize response")
      if callback then callback(self.last_error) end
      return
    end
    if result.protocolVersion ~= capabilities.protocol_version then
      self.initialization_state = "failed"
      self:_fail(("unsupported ACP protocol version %s (client supports %s)"):format(result.protocolVersion, capabilities.protocol_version))
      if callback then callback(self.last_error) end
      return
    end
    self.protocol_version = result.protocolVersion
    self.agent_capabilities = result.agentCapabilities or {}
    self.agent_info = result.agentInfo
    self.initialization_state = "initialized"
    self:_emit("initialized", result)
    if callback then callback(nil, result) end
  end)
  return true
end

function Connection:_permission_request(params, reply, id)
  self.pending_permission_requests[id] = { params = params, reply = reply }
  self:_emit("permission", params)
  local options = params.options or {}
  if #options == 0 then
    self.pending_permission_requests[id] = nil
    reply({ outcome = { outcome = "cancelled" } })
    self:_emit("permission_resolved", { request = params, outcome = "cancelled" })
    return
  end
  vim.ui.select(options, {
    prompt = params.title or "Agent requests permission",
    format_item = function(item) return item.name or item.label or item.optionId or item.kind or "permission option" end,
  }, function(choice)
    local pending = self.pending_permission_requests[id]
    if not pending then return end
    self.pending_permission_requests[id] = nil
    if choice then
      reply({ outcome = { outcome = "selected", optionId = choice.optionId } })
      self:_emit("permission_resolved", { request = params, outcome = "selected", option_id = choice.optionId })
    else
      reply({ outcome = { outcome = "cancelled" } })
      self:_emit("permission_resolved", { request = params, outcome = "cancelled" })
    end
  end)
end

function Connection:request(method, params, callback, opts)
  if self.process_state ~= "running" then return nil, "agent connection is not running" end
  if self.initialization_state ~= "initialized" and method ~= methods.initialize then
    return nil, "agent connection is not initialized"
  end
  return self.rpc:request(method, params, opts or {}, callback)
end

function Connection:notify(method, params)
  if self.process_state ~= "running" then return nil, "agent connection is not running" end
  if self.initialization_state ~= "initialized" then return nil, "agent connection is not initialized" end
  return self.rpc:notify(method, params)
end

function Connection:_on_exit(code, signal)
  if self.stop_timer then self.stop_timer:stop(); self.stop_timer:close(); self.stop_timer = nil end
  local expected = self.process_state == "stopping"
  self.process_state = "stopped"
  self.initialization_state = "uninitialized"
  if self.rpc then self.rpc:close(("agent exited with code %d"):format(code)) end
  self.active_sessions = {}
  for id, request in pairs(self.pending_permission_requests) do
    request.reply({ outcome = { outcome = "cancelled" } })
    self.pending_permission_requests[id] = nil
  end
  if not expected and code ~= 0 then self:_fail(("agent process exited with code %d (signal %d)"):format(code, signal)) end
  self:_emit("exit", { code = code, signal = signal, expected = expected })
end

function Connection:stop(force_after_ms)
  if self.process_state == "stopped" then return nil, "agent connection is not running" end
  if self.process_state == "stopping" then return nil, "agent connection is already stopping" end
  self.process_state = "stopping"
  if self.rpc then self.rpc:close("connection stopping") end
  local ok, err = self.process:shutdown()
  if not ok then self.process:kill(15) end
  self.stop_timer = vim.uv.new_timer()
  self.stop_timer:start(force_after_ms or 1000, 0, vim.schedule_wrap(function()
    if self.process_state == "stopping" and self.process then self.process:kill(9) end
  end))
  self:_emit("state", {})
  return true, err
end

function Connection:kill()
  if self.process_state == "stopped" then return nil, "agent connection is not running" end
  self.process_state = "stopping"
  return self.process:kill(9)
end

return Connection

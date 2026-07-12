local Process = require("acp_nvim.transport.process")
local JsonRpc = require("acp_nvim.transport.jsonrpc")

local Client = {}
Client.__index = Client

function Client.new(opts)
  return setmetatable({
    command = assert(opts.command), cwd = assert(opts.cwd), timeout = opts.timeout or 30000,
    state = "disconnected", capabilities = {}, info = nil, process = nil, rpc = nil,
    on_update = opts.on_update, on_permission = opts.on_permission,
    on_state = opts.on_state, on_error = opts.on_error, on_stderr = opts.on_stderr,
  }, Client)
end

function Client:_state(value)
  self.state = value
  if self.on_state then self.on_state(value) end
end

function Client:_error(message)
  if self.on_error then self.on_error(message) end
end

function Client:start(callback)
  if self.state ~= "disconnected" then return nil, "ACP client is already " .. self.state end
  self:_state("starting")
  self.process = Process.new({
    command = self.command, cwd = self.cwd,
    on_line = function(line) self.rpc:handle(line) end,
    on_stderr = self.on_stderr,
    on_exit = function(code, signal)
      if self.rpc then self.rpc:close("harness exited") end
      self:_state("disconnected")
      if code ~= 0 then self:_error(("harness exited with code %d (signal %d)"):format(code, signal)) end
    end,
  })
  self.rpc = JsonRpc.new({
    timeout = self.timeout,
    send = function(message) return self.process:send(message) end,
    on_error = function(message, detail) self:_error(detail and message .. ": " .. tostring(detail) or message) end,
  })
  self.rpc:on_notification("session/update", function(params)
    if self.on_update then self.on_update(params) end
  end)
  self.rpc:on_request("session/request_permission", function(params, reply)
    if self.on_permission then self.on_permission(params, reply) else reply({ outcome = { outcome = "cancelled" } }) end
  end)
  local ok, err = self.process:start()
  if not ok then self:_state("disconnected"); if callback then callback(err) end; return nil, err end
  self:_state("initializing")
  self.rpc:request("initialize", {
    protocolVersion = 1,
    clientCapabilities = vim.empty_dict(),
    clientInfo = { name = "acp.nvim", title = "acp.nvim", version = "0.1.0" },
  }, function(rpc_error, result)
    if rpc_error then
      local message = "ACP initialization failed: " .. rpc_error.message
      self:_state("failed"); self:_error(message); if callback then callback(message) end; return
    end
    if type(result) ~= "table" or result.protocolVersion ~= 1 then
      local message = "harness selected an unsupported ACP protocol version"
      self:_state("failed"); self:_error(message); if callback then callback(message) end; return
    end
    self.capabilities, self.info = result.agentCapabilities or {}, result.agentInfo
    self:_state("ready")
    if callback then callback(nil, result) end
  end)
  return true
end

function Client:request(method, params, callback, opts)
  if self.state ~= "ready" then return nil, "ACP client is not ready" end
  return self.rpc:request(method, params, callback, opts)
end

function Client:notify(method, params)
  if self.state ~= "ready" then return nil, "ACP client is not ready" end
  return self.rpc:notify(method, params)
end

function Client:stop()
  if self.rpc then self.rpc:close("client stopping") end
  if not self.process then return nil, "ACP client is not running" end
  return self.process:stop()
end

return Client

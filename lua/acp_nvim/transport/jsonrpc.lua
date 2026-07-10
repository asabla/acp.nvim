local JsonRpc = {}
JsonRpc.__index = JsonRpc

local ERROR = {
  parse = -32700,
  invalid_request = -32600,
  method_not_found = -32601,
  internal = -32603,
  cancelled = -32800,
  timeout = -32001,
}

function JsonRpc.new(opts)
  opts = opts or {}
  return setmetatable({
    send = assert(opts.send, "send callback is required"),
    timeout = opts.timeout or 30000,
    next_id = 1,
    pending = {},
    request_handlers = {},
    notification_handlers = {},
    on_error = opts.on_error,
    closed = false,
  }, JsonRpc)
end

function JsonRpc:_error(message, detail)
  if self.on_error then self.on_error(message, detail) end
end

function JsonRpc:_send(message)
  local ok, err = self.send(message)
  if not ok then self:_error(err); return nil, err end
  return true
end

function JsonRpc:request(method, params, opts, callback)
  if type(opts) == "function" then callback, opts = opts, {} end
  opts = opts or {}
  if self.closed then return nil, "JSON-RPC peer is closed" end
  local id = self.next_id
  self.next_id = self.next_id + 1
  local timer = vim.uv.new_timer()
  self.pending[id] = { callback = callback, timer = timer, method = method }
  local timeout = opts.timeout or self.timeout
  if timeout > 0 then
    timer:start(timeout, 0, vim.schedule_wrap(function()
      local pending = self.pending[id]
      if not pending then return end
      self.pending[id] = nil
      timer:stop(); timer:close()
      local err = { code = ERROR.timeout, message = ("request %s timed out after %dms"):format(method, timeout) }
      if pending.callback then pending.callback(err) end
    end))
  end
  local ok, err = self:_send({ jsonrpc = "2.0", id = id, method = method, params = params })
  if not ok then self:cancel(id, err, false); return nil, err end
  return id
end

function JsonRpc:notify(method, params)
  if self.closed then return nil, "JSON-RPC peer is closed" end
  return self:_send({ jsonrpc = "2.0", method = method, params = params })
end

function JsonRpc:cancel(id, reason, notify_peer)
  local pending = self.pending[id]
  if not pending then return nil, "request is not pending" end
  self.pending[id] = nil
  if pending.timer then pending.timer:stop(); pending.timer:close() end
  if notify_peer ~= false then self:notify("$/cancelRequest", { id = id }) end
  if pending.callback then
    pending.callback({ code = ERROR.cancelled, message = reason or "request cancelled" })
  end
  return true
end

function JsonRpc:on_request(method, handler) self.request_handlers[method] = handler end
function JsonRpc:on_notification(method, handler) self.notification_handlers[method] = handler end

function JsonRpc:_respond(id, result, err)
  if err then
    return self:_send({ jsonrpc = "2.0", id = id, error = err })
  end
  return self:_send({ jsonrpc = "2.0", id = id, result = result == nil and vim.NIL or result })
end

function JsonRpc:handle_line(line)
  local ok, message = pcall(vim.json.decode, line, { luanil = { object = true, array = true } })
  if not ok then self:_error("malformed JSON from agent", message); return nil, message end
  if type(message) ~= "table" or message.jsonrpc ~= "2.0" then
    self:_error("invalid JSON-RPC message", message)
    return nil, "invalid JSON-RPC message"
  end
  if message.method then
    if message.id ~= nil then
      local handler = self.request_handlers[message.method]
      if not handler then
        return self:_respond(message.id, nil, { code = ERROR.method_not_found, message = "method not found: " .. message.method })
      end
      local replied = false
      local function reply(result, err)
        if replied then return end
        replied = true
        self:_respond(message.id, result, err)
      end
      local handled, result = pcall(handler, message.params, reply, message)
      if not handled then reply(nil, { code = ERROR.internal, message = tostring(result) })
      elseif result ~= nil and not replied then reply(result) end
      return true
    end
    local handler = self.notification_handlers[message.method]
    if handler then
      local handled, err = pcall(handler, message.params, message)
      if not handled then self:_error("notification handler failed: " .. message.method, err) end
    end
    return true
  end
  if message.id == nil then return nil, "response is missing id" end
  local pending = self.pending[message.id]
  if not pending then self:_error("response for unknown request", message.id); return nil, "unknown request id" end
  self.pending[message.id] = nil
  if pending.timer then pending.timer:stop(); pending.timer:close() end
  if pending.callback then pending.callback(message.error, message.result) end
  return true
end

function JsonRpc:close(reason)
  if self.closed then return end
  self.closed = true
  local ids = {}
  for id in pairs(self.pending) do ids[#ids + 1] = id end
  for _, id in ipairs(ids) do self:cancel(id, reason or "connection closed", false) end
end

JsonRpc.errors = ERROR
return JsonRpc

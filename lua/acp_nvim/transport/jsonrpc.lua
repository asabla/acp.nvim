local JsonRpc = {}
JsonRpc.__index = JsonRpc

JsonRpc.errors = { cancelled = -32800, timeout = -32001, method_not_found = -32601, internal = -32603 }

function JsonRpc.new(opts)
  return setmetatable({
    send = assert(opts.send), timeout = opts.timeout or 30000, next_id = 1,
    pending = {}, requests = {}, notifications = {}, closed = false,
    on_error = opts.on_error,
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

function JsonRpc:request(method, params, callback, opts)
  opts = opts or {}
  if self.closed then return nil, "JSON-RPC peer is closed" end
  local id = self.next_id
  self.next_id = id + 1
  local timer = vim.uv.new_timer()
  self.pending[id] = { callback = callback, method = method, timer = timer }
  local timeout = opts.timeout == nil and self.timeout or opts.timeout
  if timeout > 0 then
    timer:start(timeout, 0, vim.schedule_wrap(function()
      local pending = self.pending[id]
      if not pending then return end
      self.pending[id] = nil
      timer:stop(); timer:close()
      if pending.callback then pending.callback({ code = JsonRpc.errors.timeout, message = method .. " timed out" }) end
    end))
  end
  local ok, err = self:_send({ jsonrpc = "2.0", id = id, method = method, params = params or vim.empty_dict() })
  if not ok then self:cancel(id, err, false); return nil, err end
  return id
end

function JsonRpc:notify(method, params)
  if self.closed then return nil, "JSON-RPC peer is closed" end
  return self:_send({ jsonrpc = "2.0", method = method, params = params or vim.empty_dict() })
end

function JsonRpc:cancel(id, reason, notify_peer)
  local pending = self.pending[id]
  if not pending then return nil, "request is not pending" end
  self.pending[id] = nil
  if pending.timer then pending.timer:stop(); pending.timer:close() end
  if notify_peer ~= false then self:notify("$/cancelRequest", { id = id }) end
  if pending.callback then pending.callback({ code = JsonRpc.errors.cancelled, message = reason or "request cancelled" }) end
  return true
end

function JsonRpc:on_request(method, callback) self.requests[method] = callback end
function JsonRpc:on_notification(method, callback) self.notifications[method] = callback end

function JsonRpc:_respond(id, result, err)
  if err then return self:_send({ jsonrpc = "2.0", id = id, error = err }) end
  return self:_send({ jsonrpc = "2.0", id = id, result = result == nil and vim.NIL or result })
end

function JsonRpc:handle(line)
  local ok, message = pcall(vim.json.decode, line, { luanil = { object = true, array = true } })
  if not ok then self:_error("malformed JSON from peer", message); return nil, message end
  if type(message) ~= "table" or message.jsonrpc ~= "2.0" then
    self:_error("invalid JSON-RPC message", message); return nil, "invalid JSON-RPC message"
  end
  if message.method then
    if message.id ~= nil then
      local callback = self.requests[message.method]
      if not callback then
        return self:_respond(message.id, nil, { code = JsonRpc.errors.method_not_found, message = "method not found" })
      end
      local replied = false
      local function reply(result, err)
        if replied then return end
        replied = true
        self:_respond(message.id, result, err)
      end
      local handled, result = pcall(callback, message.params or {}, reply)
      if not handled then reply(nil, { code = JsonRpc.errors.internal, message = tostring(result) })
      elseif result ~= nil and not replied then reply(result) end
      return true
    end
    local callback = self.notifications[message.method]
    if callback then
      local handled, err = pcall(callback, message.params or {})
      if not handled then self:_error("notification handler failed", err) end
    end
    return true
  end
  local pending = message.id ~= nil and self.pending[message.id] or nil
  if not pending then self:_error("response for unknown request", message.id); return nil, "unknown request" end
  self.pending[message.id] = nil
  if pending.timer then pending.timer:stop(); pending.timer:close() end
  if pending.callback then pending.callback(message.error, message.result) end
  return true
end

function JsonRpc:close(reason)
  if self.closed then return end
  self.closed = true
  local ids = vim.tbl_keys(self.pending)
  for _, id in ipairs(ids) do self:cancel(id, reason or "connection closed", false) end
end

return JsonRpc

local Framing = require("acp_nvim.transport.framing")

local Process = {}
Process.__index = Process

function Process.new(opts)
  local self = setmetatable({
    command = assert(opts.command), cwd = opts.cwd, state = "stopped", handle = nil,
    on_line = assert(opts.on_line), on_stderr = opts.on_stderr, on_exit = opts.on_exit,
  }, Process)
  self.framing = Framing.new(self.on_line)
  return self
end

function Process:start()
  if self.state ~= "stopped" then return nil, "process is already " .. self.state end
  self.state = "starting"
  local ok, handle = pcall(vim.system, self.command, {
    cwd = self.cwd, stdin = true, text = true,
    stdout = function(err, data)
      vim.schedule(function()
        if err then self:_stderr("stdout error: " .. err) end
        self.framing:push(data)
      end)
    end,
    stderr = function(err, data)
      vim.schedule(function()
        if err then self:_stderr("stderr error: " .. err) end
        if data and data ~= "" then self:_stderr(data) end
      end)
    end,
  }, function(result)
    vim.schedule(function()
      self.framing:finish()
      self.state, self.handle = "stopped", nil
      if self.on_exit then self.on_exit(result.code, result.signal) end
    end)
  end)
  if not ok then self.state = "stopped"; return nil, "failed to start harness: " .. tostring(handle) end
  self.handle, self.state = handle, "running"
  return true
end

function Process:_stderr(text)
  if self.on_stderr then self.on_stderr(text) end
end

function Process:send(message)
  if self.state ~= "running" or not self.handle then return nil, "harness process is not running" end
  local ok, encoded = pcall(vim.json.encode, message)
  if not ok then return nil, "failed to encode JSON: " .. tostring(encoded) end
  local wrote, err = pcall(self.handle.write, self.handle, encoded .. "\n")
  if not wrote then return nil, "failed to write to harness: " .. tostring(err) end
  return true
end

function Process:stop()
  if self.state ~= "running" or not self.handle then return nil, "harness process is not running" end
  self.state = "stopping"
  local ok, err = pcall(self.handle.write, self.handle, nil)
  if not ok then self.handle:kill(15); return nil, tostring(err) end
  return true
end

function Process:kill()
  if not self.handle then return nil, "harness process is not running" end
  self.state = "stopping"
  self.handle:kill(9)
  return true
end

return Process

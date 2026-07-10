local Process = {}
Process.__index = Process

function Process.new(opts)
  assert(type(opts) == "table", "process options are required")
  return setmetatable({
    command = opts.command,
    cwd = opts.cwd,
    on_message = opts.on_message,
    on_stderr = opts.on_stderr,
    on_exit = opts.on_exit,
    state = "stopped",
    stdout_buffer = "",
    handle = nil,
  }, Process)
end

function Process:_stdout(data)
  if not data or data == "" then return end
  self.stdout_buffer = self.stdout_buffer .. data
  while true do
    local newline = self.stdout_buffer:find("\n", 1, true)
    if not newline then break end
    local line = self.stdout_buffer:sub(1, newline - 1):gsub("\r$", "")
    self.stdout_buffer = self.stdout_buffer:sub(newline + 1)
    if line ~= "" and self.on_message then self.on_message(line) end
  end
end

function Process:start()
  if self.state ~= "stopped" then return nil, "process is already " .. self.state end
  if type(self.command) ~= "table" or #self.command == 0 then
    return nil, "cannot start process: command is missing"
  end
  self.state = "starting"
  local ok, result = pcall(vim.system, self.command, {
    cwd = self.cwd,
    stdin = true,
    text = true,
    stdout = function(err, data)
      vim.schedule(function()
        if err and self.on_stderr then self.on_stderr("stdout error: " .. err) end
        self:_stdout(data)
      end)
    end,
    stderr = function(err, data)
      vim.schedule(function()
        if err and self.on_stderr then self.on_stderr("stderr error: " .. err) end
        if data and data ~= "" and self.on_stderr then self.on_stderr(data) end
      end)
    end,
  }, function(completed)
    vim.schedule(function()
      self.state = "stopped"
      self.handle = nil
      if self.stdout_buffer ~= "" then
        local trailing = self.stdout_buffer
        self.stdout_buffer = ""
        if self.on_message then self.on_message(trailing) end
      end
      if self.on_exit then self.on_exit(completed.code, completed.signal) end
    end)
  end)
  if not ok then
    self.state = "stopped"
    return nil, "failed to start agent: " .. tostring(result)
  end
  self.handle = result
  self.state = "running"
  return true
end

function Process:write_json(message)
  if self.state ~= "running" or not self.handle then return nil, "agent process is not running" end
  local ok, encoded = pcall(vim.json.encode, message)
  if not ok then return nil, "failed to encode JSON: " .. tostring(encoded) end
  local wrote, err = pcall(self.handle.write, self.handle, encoded .. "\n")
  if not wrote then return nil, "failed to write to agent: " .. tostring(err) end
  return true
end

function Process:shutdown()
  if self.state ~= "running" or not self.handle then return nil, "agent process is not running" end
  self.state = "stopping"
  local ok, err = pcall(self.handle.write, self.handle, nil)
  if not ok then return nil, "failed to close agent stdin: " .. tostring(err) end
  return true
end

function Process:kill(signal)
  if not self.handle then return nil, "agent process is not running" end
  self.state = "stopping"
  local ok, err = pcall(self.handle.kill, self.handle, signal or 15)
  if not ok then return nil, "failed to terminate agent: " .. tostring(err) end
  return true
end

return Process

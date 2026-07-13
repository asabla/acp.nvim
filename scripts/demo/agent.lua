local sessions = {}

local function send(message)
  io.stdout:write(vim.json.encode(message) .. "\n")
  io.stdout:flush()
end

local function reply(id, result)
  send({ jsonrpc = "2.0", id = id, result = result or vim.empty_dict() })
end

local function update(session_id, value)
  send({
    jsonrpc = "2.0",
    method = "session/update",
    params = { sessionId = session_id, update = value },
  })
end

local function read(path)
  local file = assert(io.open(path, "rb"))
  local value = file:read("*a")
  file:close()
  return value
end

local function write(path, value)
  local file = assert(io.open(path, "wb"))
  file:write(value)
  file:close()
end

local replacement = [[local M = {}

local function sum_prices(items)
  local total = 0
  for _, item in ipairs(items) do
    total = total + item.price
  end
  return total
end

function M.invoice_total(items)
  return sum_prices(items)
end

return M
]]

for line in io.lines() do
  local message = vim.json.decode(line)
  if message.method == "initialize" then
    reply(message.id, {
      protocolVersion = 1,
      agentCapabilities = vim.empty_dict(),
      agentInfo = { name = "acp.nvim demo", version = "1" },
    })
  elseif message.method == "session/new" then
    local id = "demo-session"
    sessions[id] = message.params.cwd
    reply(message.id, { sessionId = id })
  elseif message.method == "session/prompt" then
    local session_id = message.params.sessionId
    local path = assert(sessions[session_id]) .. "/calculator.lua"
    local original = read(path)

    update(session_id, {
      sessionUpdate = "plan",
      entries = { { status = "in_progress", content = "Extract the calculation helper" } },
    })
    vim.uv.sleep(350)
    update(session_id, {
      sessionUpdate = "tool_call",
      toolCallId = "edit-calculator",
      title = "Editing calculator.lua",
      status = "in_progress",
    })
    vim.uv.sleep(650)

    write(path, replacement)
    update(session_id, {
      sessionUpdate = "tool_call_update",
      toolCallId = "edit-calculator",
      title = "Edited calculator.lua",
      status = "completed",
      content = {
        { type = "diff", path = path, oldText = original, newText = replacement },
      },
    })
    update(session_id, {
      sessionUpdate = "plan",
      entries = { { status = "completed", content = "Extract the calculation helper" } },
    })
    update(session_id, {
      sessionUpdate = "agent_message_chunk",
      messageId = "demo-response",
      content = {
        type = "text",
        text = "Extracted the price calculation into a named helper and kept the public API unchanged.",
      },
    })
    vim.uv.sleep(250)
    reply(message.id, { stopReason = "end_turn" })
  elseif message.id then
    send({
      jsonrpc = "2.0",
      id = message.id,
      error = { code = -32601, message = "method not found" },
    })
  end
end

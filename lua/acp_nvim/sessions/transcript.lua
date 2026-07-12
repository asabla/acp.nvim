local Transcript = {}
Transcript.__index = Transcript

function Transcript.new()
  return setmetatable({ events = {}, tools = {}, tool_order = {}, plan = nil, tool_count = 0, diffs = {}, diff_order = {} }, Transcript)
end

function Transcript:add_user(text)
  self.events[#self.events + 1] = { type = "user", text = text }
end

function Transcript:update(payload)
  local update = payload.update or payload
  local kind = update.sessionUpdate or update.type
  if kind == "agent_message_chunk" or kind == "agent_thought_chunk" or kind == "user_message_chunk" then
    local text = update.content and update.content.text or ""
    local event_type = kind == "agent_message_chunk" and "agent" or (kind == "user_message_chunk" and "user" or "thought")
    local last = self.events[#self.events]
    if last and last.type == event_type and last.message_id == update.messageId then last.text = last.text .. text
    else self.events[#self.events + 1] = { type = event_type, text = text, message_id = update.messageId } end
  elseif kind == "tool_call" then
    local id = update.toolCallId
    if not self.tools[id] then
      self.tools[id] = { id = id, title = update.title or "Tool", status = update.status or "pending" }
      self.tool_order[#self.tool_order + 1] = id; self.tool_count = self.tool_count + 1
    end
    self.tools[id].title, self.tools[id].status = update.title or self.tools[id].title, update.status or self.tools[id].status
  elseif kind == "tool_call_update" then
    local tool = self.tools[update.toolCallId]
    if tool then
      tool.title, tool.status = update.title or tool.title, update.status or tool.status
      tool.content = update.content or tool.content
    end
  elseif kind == "plan" then
    self.plan = update.entries or update.plan or {}
  elseif kind == "session_info_update" then
    self.info = vim.tbl_extend("force", self.info or {}, update)
  elseif kind then
    self.events[#self.events + 1] = { type = "status", text = tostring(kind) }
  end
  if kind == "tool_call" or kind == "tool_call_update" then
    for _, content in ipairs(update.content or {}) do
      if content.type == "diff" and content.path then
        if not self.diffs[content.path] then self.diff_order[#self.diff_order + 1] = content.path end
        self.diffs[content.path] = vim.deepcopy(content)
      end
    end
  end
end

function Transcript:activity()
  for index = #self.tool_order, 1, -1 do
    local tool = self.tools[self.tool_order[index]]
    if tool.status ~= "completed" and tool.status ~= "failed" then return tool.title end
  end
end

return Transcript

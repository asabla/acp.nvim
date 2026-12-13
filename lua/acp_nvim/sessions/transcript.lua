local Transcript = {}
Transcript.__index = Transcript

function Transcript.new()
  return setmetatable({
    events = {}, message_events = {}, status_seen = {}, tools = {}, tool_order = {},
    plan = nil, tool_count = 0, diffs = {}, diff_order = {}, replay = nil,
  }, Transcript)
end

function Transcript:add_user(text)
  self.events[#self.events + 1] = { type = "user", text = text }
end

local reusable_event

function Transcript:begin_replay()
  self.replay = { messages = {}, order = {}, anonymous = {}, claimed = {} }
end

function Transcript:end_replay()
  local replay = self.replay
  if not replay then return end
  for _, id in ipairs(replay.order) do
    local record = replay.messages[id]
    record.event.text = record.text
    record.event.message_id = id
    self.message_events[id] = record.event
  end
  for _, record in ipairs(replay.anonymous) do
    local event = reusable_event(self, record.type, record.text)
    if event then event.text = record.text
    else self.events[#self.events + 1] = { type = record.type, text = record.text } end
  end
  self.replay = nil
end

reusable_event = function(transcript, event_type, text)
  local replay = transcript.replay
  for _, event in ipairs(transcript.events) do
    if not event.message_id and not replay.claimed[event] and event.type == event_type then
      if event.text == text or text:sub(1, #event.text) == event.text then replay.claimed[event] = true; return event end
    end
  end
end

local function token_count(value)
  return type(value) == "number" and value >= 0 and value % 1 == 0
end

function Transcript:set_usage(usage)
  self.tokens = nil
  if type(usage) == "table" and token_count(usage.inputTokens) and token_count(usage.outputTokens)
      and token_count(usage.totalTokens) then
    self.tokens = { input = usage.inputTokens, output = usage.outputTokens, total = usage.totalTokens }
  end
end

function Transcript:update(payload)
  local update = payload.update or payload
  local kind = update.sessionUpdate or update.type
  if kind == "agent_message_chunk" or kind == "agent_thought_chunk" or kind == "user_message_chunk" then
    local text = update.content and update.content.text or ""
    local event_type = kind == "agent_message_chunk" and "agent" or (kind == "user_message_chunk" and "user" or "thought")
    if self.replay and not update.messageId then
      local last = self.replay.anonymous[#self.replay.anonymous]
      if last and last.type == event_type then last.text = last.text .. text
      else self.replay.anonymous[#self.replay.anonymous + 1] = { type = event_type, text = text } end
    elseif self.replay and update.messageId then
      local record = self.replay.messages[update.messageId]
      if not record then
        local event = self.message_events[update.messageId] or reusable_event(self, event_type, text)
        if not event then event = { type = event_type, text = "", message_id = update.messageId }; self.events[#self.events + 1] = event end
        record = { event = event, text = "" }; self.replay.messages[update.messageId] = record
        self.replay.order[#self.replay.order + 1] = update.messageId
      end
      record.text = record.text .. text
    elseif update.messageId and self.message_events[update.messageId] then
      self.message_events[update.messageId].text = self.message_events[update.messageId].text .. text
    else
      local last = self.events[#self.events]
      if last and last.type == event_type and last.message_id == update.messageId then last.text = last.text .. text
      else
        local event = { type = event_type, text = text, message_id = update.messageId }
        self.events[#self.events + 1] = event
        if update.messageId then self.message_events[update.messageId] = event end
      end
    end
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
  elseif kind == "usage_update" then
    if token_count(update.used) and token_count(update.size) then
      self.context = { used = update.used, size = update.size }
    end
  elseif kind == "session_info_update" then
    self.info = vim.tbl_extend("force", self.info or {}, update)
  elseif kind and not self.status_seen[kind] then
    self.status_seen[kind] = true; self.events[#self.events + 1] = { type = "status", text = tostring(kind) }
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

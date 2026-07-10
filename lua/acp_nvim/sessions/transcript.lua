local Transcript = {}
Transcript.__index = Transcript

function Transcript.new()
  return setmetatable({ entries = {}, listeners = {}, seen = {} }, Transcript)
end

function Transcript:add(kind, data)
  local entry = vim.tbl_extend("force", { kind = kind, timestamp = os.time() }, data or {})
  local identity = entry.event_id or entry.message_id or entry.tool_call_id
  local signature = identity and vim.fn.sha256(vim.json.encode({ text = entry.text, status = entry.status, raw = entry.raw, entries = entry.entries })) or nil
  local dedupe_key = identity and table.concat({ entry.session_id or "", kind, tostring(identity), signature }, "\0") or nil
  if dedupe_key and self.seen[dedupe_key] then return self.seen[dedupe_key], false end
  self.entries[#self.entries + 1] = entry
  if dedupe_key then self.seen[dedupe_key] = entry end
  for _, listener in ipairs(self.listeners) do listener(entry, self.entries) end
  return entry, true
end

function Transcript:restore(events)
  local added = 0
  for _, event in ipairs(events or {}) do
    local _, inserted = self:add(event.kind, event)
    if inserted then added = added + 1 end
  end
  return added
end

function Transcript:events_for(session_id)
  local result = {}
  for _, event in ipairs(self.entries) do if event.session_id == session_id then result[#result + 1] = vim.deepcopy(event) end end
  return result
end

function Transcript:subscribe(listener)
  self.listeners[#self.listeners + 1] = listener
end

return Transcript

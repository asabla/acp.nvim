local Transcript = {}
Transcript.__index = Transcript

function Transcript.new()
  return setmetatable({ entries = {}, listeners = {} }, Transcript)
end

function Transcript:add(kind, data)
  local entry = vim.tbl_extend("force", { kind = kind, timestamp = os.time() }, data or {})
  self.entries[#self.entries + 1] = entry
  for _, listener in ipairs(self.listeners) do listener(entry, self.entries) end
  return entry
end

function Transcript:subscribe(listener)
  self.listeners[#self.listeners + 1] = listener
end

return Transcript

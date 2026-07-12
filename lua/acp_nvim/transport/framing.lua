local Framing = {}
Framing.__index = Framing

function Framing.new(on_line)
  return setmetatable({ buffer = "", on_line = assert(on_line) }, Framing)
end

function Framing:push(chunk)
  if not chunk or chunk == "" then return end
  self.buffer = self.buffer .. chunk
  while true do
    local newline = self.buffer:find("\n", 1, true)
    if not newline then return end
    local line = self.buffer:sub(1, newline - 1):gsub("\r$", "")
    self.buffer = self.buffer:sub(newline + 1)
    if line ~= "" then self.on_line(line) end
  end
end

function Framing:finish()
  if self.buffer == "" then return end
  local line = self.buffer:gsub("\r$", "")
  self.buffer = ""
  if line ~= "" then self.on_line(line) end
end

return Framing

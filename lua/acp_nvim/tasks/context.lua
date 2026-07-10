local M = {}

local function now() return os.date("!%Y-%m-%dT%H:%M:%SZ") end

local function id()
  return ("context-%x-%x"):format(os.time(), vim.uv.hrtime() % 0xffffffff)
end

---@class AcpContextSelection
---@field id string
---@field anchor AcpAnchor
---@field created_at string
---@field status "ready"|"stale"
---@field error string|nil
---@field instruction string|nil

function M.new(anchor, opts)
  opts = opts or {}
  local instruction = type(opts.instruction) == "string" and opts.instruction or nil
  if not instruction and type(opts.legacy_instruction) == "string" then instruction = opts.legacy_instruction end
  return {
    id = opts.id or id(), anchor = assert(anchor), created_at = opts.created_at or now(),
    status = opts.status or "ready", error = opts.error, instruction = instruction,
    legacy_instruction = opts.legacy_instruction,
  }
end

return M

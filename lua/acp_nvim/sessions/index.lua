local Index = {}
Index.__index = Index

---@class AcpSessionIndexEntry
---@field provider string
---@field session_id string
---@field cwd string
---@field title string|nil
---@field updated_at string|nil
---@field created_at string|nil
---@field last_opened_at string|nil
---@field transcript_cached boolean
---@field status string|nil
---@field availability string|nil
---@field source string|nil

local function key(provider, session_id) return provider .. "\0" .. session_id end
local function now() return os.date("!%Y-%m-%dT%H:%M:%SZ") end

function Index.new(store, opts)
  opts = opts or {}
  local entries, err = store:load_global("sessions", {})
  for _, entry in pairs(entries) do entry.availability, entry.source = "local_only", "local" end
  return setmetatable({ store = store, entries = entries, cache_enabled = opts.cache_enabled ~= false, load_error = err }, Index)
end

function Index:_save() return self.store:save_global("sessions", self.entries) end

function Index:upsert(entry)
  local id = key(assert(entry.provider), assert(entry.session_id))
  local current = self.entries[id] or { created_at = entry.created_at or now(), transcript_cached = false }
  for field, value in pairs(entry) do if value ~= nil then current[field] = value end end
  current.updated_at = entry.updated_at or current.updated_at or now()
  self.entries[id] = current
  self:_save()
  return current
end

function Index:get(provider, session_id) return self.entries[key(provider, session_id)] end

function Index:remove(provider, session_id)
  local id = key(provider, session_id)
  if not self.entries[id] then return nil, "session is not in the local index" end
  self.entries[id] = nil
  self:_save()
  return true
end

function Index:all(filters)
  filters = filters or {}
  local result = {}
  for _, entry in pairs(self.entries) do
    local query = filters.query and filters.query:lower()
    if (not filters.provider or entry.provider == filters.provider)
      and (not filters.cwd or vim.fs.normalize(entry.cwd) == vim.fs.normalize(filters.cwd))
      and (not query or (entry.title or ""):lower():find(query, 1, true) or entry.session_id:lower():find(query, 1, true)) then
      local copy = vim.deepcopy(entry)
      copy.source = copy.source or "local"
      copy.availability = copy.availability or "local_only"
      result[#result + 1] = copy
    end
  end
  table.sort(result, function(a, b) return (a.updated_at or a.created_at or "") > (b.updated_at or b.created_at or "") end)
  return result
end

function Index:merge_provider(provider, sessions)
  local merged = {}
  for _, session in ipairs(sessions or {}) do
    local entry = self:upsert({
      provider = provider, session_id = session.sessionId, cwd = session.cwd,
      title = session.title, updated_at = session.updatedAt,
      availability = "provider", source = "provider",
    })
    merged[key(provider, session.sessionId)] = vim.deepcopy(entry)
  end
  for _, entry in ipairs(self:all({ provider = provider })) do
    local id = key(provider, entry.session_id)
    if not merged[id] then entry.availability, entry.source = "local_only", "local"; merged[id] = entry end
  end
  local result = {}
  for _, entry in pairs(merged) do result[#result + 1] = entry end
  table.sort(result, function(a, b) return (a.updated_at or "") > (b.updated_at or "") end)
  return result
end

function Index:cache_transcript(provider, session_id, events)
  if not self.cache_enabled then return true end
  local ok, err = self.store:save_transcript(provider, session_id, events)
  if ok then self:upsert({ provider = provider, session_id = session_id, transcript_cached = true }) end
  return ok, err
end

function Index:cached_transcript(provider, session_id)
  if not self.cache_enabled then return {}, "transcript caching is disabled" end
  return self.store:load_transcript(provider, session_id)
end

return Index

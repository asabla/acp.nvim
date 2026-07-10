local M = {}
M.schema_version = 1

local function join(...)
  local path = table.concat({ ... }, "/"):gsub("/+", "/")
  return path
end

function M.project_root(path)
  path = path or vim.fn.getcwd()
  local start = vim.fn.isdirectory(path) == 1 and path or vim.fs.dirname(path)
  return vim.fs.normalize(vim.fs.root(start, ".git") or vim.fn.fnamemodify(start, ":p"))
end

function M.new(opts)
  opts = opts or {}
  return setmetatable({
    base_dir = opts.base_dir or join(vim.fn.stdpath("state"), "acp-nvim"),
    project_state_enabled = opts.project_state_enabled ~= false,
  }, { __index = M })
end

function M:project_dir(root)
  return join(self.base_dir, "projects", vim.fn.sha256(vim.fs.normalize(root)))
end

function M:path(root, kind)
  return join(self:project_dir(root), kind == "queue" and "queues.json" or "tasks.json")
end

function M:global_path(kind)
  return join(self.base_dir, kind .. ".json")
end

function M:transcript_path(provider, session_id)
  return join(self.base_dir, "transcripts", vim.fn.sha256(provider .. "\0" .. session_id) .. ".json")
end

local function write_all(path, data)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local temp = path .. ".tmp-" .. tostring(vim.uv.hrtime())
  local fd, open_err = vim.uv.fs_open(temp, "w", 384)
  if not fd then return nil, "cannot open temporary state file: " .. tostring(open_err) end
  local wrote, write_err = vim.uv.fs_write(fd, data, -1)
  if not wrote then vim.uv.fs_close(fd); vim.uv.fs_unlink(temp); return nil, "cannot write state: " .. tostring(write_err) end
  vim.uv.fs_fsync(fd)
  vim.uv.fs_close(fd)
  local ok, rename_err = vim.uv.fs_rename(temp, path)
  if not ok then vim.uv.fs_unlink(temp); return nil, "cannot replace state file: " .. tostring(rename_err) end
  return true
end

function M:save(root, kind, value)
  local payload = { schema_version = M.schema_version, data = value }
  local ok, encoded = pcall(vim.json.encode, payload)
  if not ok then return nil, "cannot encode state: " .. tostring(encoded) end
  return write_all(self:path(root, kind), encoded .. "\n")
end

function M:save_global(kind, value)
  local payload = { schema_version = M.schema_version, data = value }
  local ok, encoded = pcall(vim.json.encode, payload)
  if not ok then return nil, "cannot encode state: " .. tostring(encoded) end
  return write_all(self:global_path(kind), encoded .. "\n")
end

function M:load(root, kind, default)
  local path = self:path(root, kind)
  local fd = vim.uv.fs_open(path, "r", 438)
  if not fd then return vim.deepcopy(default) end
  local stat = vim.uv.fs_fstat(fd)
  local content = stat and vim.uv.fs_read(fd, stat.size, 0)
  vim.uv.fs_close(fd)
  local ok, decoded = pcall(vim.json.decode, content or "")
  if not ok or type(decoded) ~= "table" or type(decoded.schema_version) ~= "number" or decoded.data == nil then
    local corrupt = path .. ".corrupt-" .. os.date("!%Y%m%dT%H%M%SZ")
    vim.uv.fs_rename(path, corrupt)
    return vim.deepcopy(default), "state file was corrupt and moved to " .. corrupt
  end
  if decoded.schema_version > M.schema_version then
    return vim.deepcopy(default), ("state schema %d is newer than supported schema %d"):format(decoded.schema_version, M.schema_version)
  end
  if decoded.schema_version < M.schema_version then
    local backup = path .. ".bak-" .. os.date("!%Y%m%dT%H%M%SZ")
    vim.uv.fs_copyfile(path, backup)
    return vim.deepcopy(default), "state migration is not available; backup created at " .. backup
  end
  return decoded.data
end

function M:load_global(kind, default)
  local path = self:global_path(kind)
  local fd = vim.uv.fs_open(path, "r", 438)
  if not fd then return vim.deepcopy(default) end
  local stat = vim.uv.fs_fstat(fd)
  local content = stat and vim.uv.fs_read(fd, stat.size, 0)
  vim.uv.fs_close(fd)
  local ok, decoded = pcall(vim.json.decode, content or "")
  if not ok or type(decoded) ~= "table" or decoded.schema_version ~= M.schema_version or decoded.data == nil then
    local corrupt = path .. ".corrupt-" .. os.date("!%Y%m%dT%H%M%SZ") .. "-" .. tostring(vim.uv.hrtime())
    vim.uv.fs_rename(path, corrupt)
    return vim.deepcopy(default), "state file was invalid and moved to " .. corrupt
  end
  return decoded.data
end

function M:save_transcript(provider, session_id, events)
  local payload = { schema_version = M.schema_version, provider = provider, session_id = session_id, events = events }
  local ok, encoded = pcall(vim.json.encode, payload)
  if not ok then return nil, "cannot encode transcript: " .. tostring(encoded) end
  return write_all(self:transcript_path(provider, session_id), encoded .. "\n")
end

function M:load_transcript(provider, session_id)
  local path = self:transcript_path(provider, session_id)
  local fd = vim.uv.fs_open(path, "r", 438)
  if not fd then return {} end
  local stat = vim.uv.fs_fstat(fd)
  local content = stat and vim.uv.fs_read(fd, stat.size, 0)
  vim.uv.fs_close(fd)
  local ok, decoded = pcall(vim.json.decode, content or "")
  if not ok or type(decoded) ~= "table" or decoded.schema_version ~= M.schema_version or type(decoded.events) ~= "table" then
    return {}, "cached transcript is corrupt: " .. path
  end
  return decoded.events
end

function M:save_tasks(root, tasks)
  if not self.project_state_enabled then return true end
  return self:save(root, "tasks", tasks)
end
function M:load_tasks(root)
  if not self.project_state_enabled then return {} end
  return self:load(root, "tasks", {})
end
function M:save_queue(root, queue)
  if not self.project_state_enabled then return true end
  return self:save(root, "queue", queue)
end
function M:load_queue(root)
  if not self.project_state_enabled then return { state = "idle", order = {} } end
  return self:load(root, "queue", { state = "idle", order = {} })
end

return M

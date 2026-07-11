local M = {}

---@class AcpTask
---@field id string
---@field project_root string
---@field anchor AcpAnchor|nil
---@field anchors AcpAnchor[]
---@field instruction string
---@field provider string
---@field model string|nil
---@field status "draft"|"queued"|"blocked"|"running"|"waiting_permission"|"needs_review"|"completed"|"failed"|"cancelled"|"stale"
---@field session_policy "new"|"current"|"named"
---@field session_id string|nil
---@field dependencies string[]
---@field created_at string
---@field started_at string|nil
---@field completed_at string|nil
---@field base_git_head string|nil
---@field result table|nil
---@field attempts table[]
---@field metadata table
---@field review table|nil

M.statuses = {
  draft = true, queued = true, blocked = true, running = true,
  waiting_permission = true, needs_review = true, completed = true,
  failed = true, cancelled = true, stale = true,
}

M.transitions = {
  draft = { queued = true, blocked = true, running = true, cancelled = true, stale = true },
  queued = { blocked = true, running = true, cancelled = true, stale = true },
  blocked = { queued = true, cancelled = true, stale = true },
  running = { waiting_permission = true, needs_review = true, completed = true, failed = true, cancelled = true, stale = true },
  waiting_permission = { running = true, failed = true, cancelled = true },
  needs_review = { completed = true, queued = true, cancelled = true },
  completed = { queued = true, cancelled = true },
  failed = { queued = true, cancelled = true },
  cancelled = { queued = true },
  stale = { queued = true, cancelled = true },
}

local function now()
  return os.date("!%Y-%m-%dT%H:%M:%SZ")
end

local function id(prefix)
  return ("%s-%x-%x"):format(prefix, os.time(), vim.uv.hrtime() % 0xffffffff)
end

function M.new(opts)
  assert(type(opts) == "table", "task options are required")
  return {
    id = opts.id or id("task"),
    project_root = assert(opts.project_root),
    anchor = opts.anchor,
    anchors = opts.anchors or (opts.anchor and { opts.anchor } or {}),
    instruction = assert(opts.instruction),
    provider = assert(opts.provider),
    model = opts.model,
    status = opts.status or "draft",
    session_policy = opts.session_policy or "new",
    session_id = opts.session_id,
    dependencies = opts.dependencies or {},
    created_at = opts.created_at or now(),
    started_at = opts.started_at,
    completed_at = opts.completed_at,
    base_git_head = opts.base_git_head,
    result = opts.result,
    attempts = opts.attempts or {},
    metadata = opts.metadata or {},
    review = opts.review,
  }
end

function M.transition(task, next_status, detail)
  if not M.statuses[next_status] then return nil, "unknown task status " .. tostring(next_status) end
  if task.status == next_status then return true end
  if not (M.transitions[task.status] and M.transitions[task.status][next_status]) then
    return nil, ("invalid task transition %s -> %s"):format(tostring(task.status), next_status)
  end
  task.status = next_status
  if next_status == "running" and not task.started_at then task.started_at = now() end
  if next_status == "completed" or next_status == "failed" or next_status == "cancelled" then task.completed_at = now() end
  if detail then task.last_error = detail end
  return true
end

function M.begin_attempt(task)
  local attempt = { id = id("run"), number = #task.attempts + 1, started_at = now(), status = "running" }
  task.attempts[#task.attempts + 1] = attempt
  return attempt
end

function M.finish_attempt(task, status, result)
  local attempt = task.attempts[#task.attempts]
  if not attempt then return nil, "task has no active attempt" end
  attempt.status = status
  attempt.completed_at = now()
  attempt.result = result
  return attempt
end

function M.dependencies_complete(task, tasks_by_id)
  for _, dependency in ipairs(task.dependencies or {}) do
    local dep = tasks_by_id[dependency]
    if not dep or dep.status ~= "completed" then return false, dependency end
  end
  return true
end

return M

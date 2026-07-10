local Model = require("acp_nvim.tasks.model")

local Queue = {}
Queue.__index = Queue

function Queue.new(opts)
  opts = opts or {}
  return setmetatable({
    tasks = {},
    order = {},
    state = "idle",
    pause_reason = nil,
    active_task_id = nil,
    concurrency = 1,
    failure_policy = opts.failure_policy or "pause",
    review_policy = opts.review_policy or "after_each",
    executor = assert(opts.executor, "queue executor is required"),
    cancel_executor = opts.cancel_executor,
    validate = opts.validate,
    on_change = opts.on_change,
  }, Queue)
end

function Queue:_changed()
  if self.on_change then self.on_change(self) end
end

function Queue:add(task)
  if self.tasks[task.id] then return nil, "task already exists: " .. task.id end
  for _, existing in ipairs(self:list()) do
    if existing.status == "queued" or existing.status == "blocked" or existing.status == "running" or existing.status == "waiting_permission" then
      return nil, "a harness run is already pending or active; context selections are combined into one run"
    end
  end
  self.tasks[task.id] = task
  self.order[#self.order + 1] = task.id
  local ready = Model.dependencies_complete(task, self.tasks)
  local status = ready and "queued" or "blocked"
  local ok, err = Model.transition(task, status)
  if not ok then self.tasks[task.id] = nil; table.remove(self.order); return nil, err end
  self:_changed()
  if self.state == "running" then self:_dispatch() end
  return task
end

function Queue:get(id) return self.tasks[id] end

function Queue:list()
  local result = {}
  for _, id in ipairs(self.order) do if self.tasks[id] then result[#result + 1] = self.tasks[id] end end
  return result
end

function Queue:start()
  if self.state == "running" then return nil, "queue is already running" end
  self.state, self.pause_reason = "running", nil
  self:_changed()
  self:_dispatch()
  return true
end

function Queue:pause(reason)
  if self.state ~= "running" then return nil, "queue is not running" end
  self.state, self.pause_reason = "paused", reason or "paused by user"
  self:_changed()
  return true
end

function Queue:resume()
  if self.state ~= "paused" and self.state ~= "idle" then return nil, "queue is not paused" end
  self.state, self.pause_reason = "running", nil
  self:_changed()
  self:_dispatch()
  return true
end

function Queue:_next()
  local blocked = false
  for _, id in ipairs(self.order) do
    local task = self.tasks[id]
    if task and (task.status == "queued" or task.status == "blocked") then
      local ready = Model.dependencies_complete(task, self.tasks)
      if ready then
        if task.status == "blocked" then Model.transition(task, "queued") end
        return task
      end
      blocked = true
      if task.status == "queued" then Model.transition(task, "blocked") end
    end
  end
  return nil, blocked
end

function Queue:_dispatch()
  if self.state ~= "running" or self.active_task_id then return end
  local task, blocked = self:_next()
  if not task then
    self.state = blocked and "paused" or "idle"
    self.pause_reason = blocked and "tasks are blocked by incomplete dependencies" or nil
    self:_changed()
    return
  end
  if self.validate then
    local ok, err = self.validate(task)
    if not ok then
      Model.transition(task, "stale", err)
      self.state, self.pause_reason = "paused", "task anchor is stale: " .. tostring(err)
      self:_changed()
      return
    end
  end
  local ok, err = Model.transition(task, "running")
  if not ok then
    self.state, self.pause_reason = "paused", err
    self:_changed()
    return
  end
  self.active_task_id = task.id
  Model.begin_attempt(task)
  self:_changed()
  local finished = false
  local function done(execution_error, result)
    if finished then return end
    finished = true
    self.active_task_id = nil
    if task.status == "cancelled" then
      Model.finish_attempt(task, "cancelled", result or { error = execution_error })
      task.result = result or task.result
    elseif execution_error then
      Model.finish_attempt(task, "failed", result or { error = execution_error })
      Model.transition(task, "failed", tostring(execution_error))
      task.result = result or task.result
      if self.failure_policy == "pause" then
        self.state, self.pause_reason = "paused", "task failed: " .. tostring(execution_error)
      end
    elseif self.review_policy == "after_each" or self.review_policy == "after_queue"
      or (type(result) == "table" and result.possible_buffer_conflict) then
      Model.finish_attempt(task, "needs_review", result)
      Model.transition(task, "needs_review")
      task.result = result
      if self.review_policy == "after_each" or (type(result) == "table" and result.possible_buffer_conflict) then
        self.state, self.pause_reason = "paused", "task needs review"
      end
    else
      Model.finish_attempt(task, "completed", result)
      Model.transition(task, "completed")
      task.result = result
    end
    self:_changed()
    if self.state == "running" then self:_dispatch() end
  end
  local invoked, invoke_err = pcall(self.executor, task, done)
  if not invoked then done(invoke_err) end
end

function Queue:approve(id)
  local task = self.tasks[id]
  if not task then return nil, "unknown task " .. tostring(id) end
  if task.status ~= "needs_review" then return nil, "task does not need review" end
  local ok, err = Model.transition(task, "completed")
  if not ok then return nil, err end
  self:_changed()
  return true
end

function Queue:cancel(id)
  id = id or self.active_task_id
  local task = id and self.tasks[id]
  if not task then return nil, "no task to cancel" end
  if task.status ~= "running" and task.status ~= "waiting_permission" and task.status ~= "queued" and task.status ~= "blocked" then
    return nil, "task cannot be cancelled from status " .. task.status
  end
  if id == self.active_task_id and self.cancel_executor then
    local ok, err = self.cancel_executor(task)
    if not ok then return nil, err end
  end
  local ok, err = Model.transition(task, "cancelled")
  if not ok then return nil, err end
  if id == self.active_task_id and not self.cancel_executor then
    self.active_task_id = nil
    Model.finish_attempt(task, "cancelled", { cancelled = true })
  end
  self:_changed()
  if self.state == "running" and not self.active_task_id then self:_dispatch() end
  return true
end

function Queue:retry(id)
  local task = self.tasks[id]
  if not task then return nil, "unknown task " .. tostring(id) end
  if task.status ~= "failed" and task.status ~= "cancelled" and task.status ~= "completed" and task.status ~= "needs_review" then
    return nil, "task cannot be retried from status " .. task.status
  end
  if self.active_task_id and self.active_task_id ~= id then return nil, "another harness run is active" end
  for _, existing in ipairs(self:list()) do
    if existing.id ~= id and (existing.status == "queued" or existing.status == "blocked" or existing.status == "running" or existing.status == "waiting_permission") then
      return nil, "another harness run is pending or active"
    end
  end
  local ok, err = Model.transition(task, "queued")
  if not ok then return nil, err end
  task.completed_at, task.last_error = nil, nil
  self:_changed()
  if self.state == "running" then self:_dispatch() end
  return true
end

function Queue:delete(id)
  if id == self.active_task_id then return nil, "cannot delete the active task; cancel it first" end
  local task = self.tasks[id]
  if not task then return nil, "unknown task " .. tostring(id) end
  self.tasks[id] = nil
  for index, ordered_id in ipairs(self.order) do if ordered_id == id then table.remove(self.order, index); break end end
  self:_changed()
  return task
end

function Queue:move(id, delta)
  local index
  for i, ordered_id in ipairs(self.order) do if ordered_id == id then index = i; break end end
  if not index then return nil, "unknown task " .. tostring(id) end
  local target = math.max(1, math.min(#self.order, index + delta))
  if target == index then return true end
  table.remove(self.order, index)
  table.insert(self.order, target, id)
  self:_changed()
  return true
end

function Queue:clear_pending()
  local removed = 0
  for index = #self.order, 1, -1 do
    local id, task = self.order[index], self.tasks[self.order[index]]
    if task and (task.status == "draft" or task.status == "queued" or task.status == "blocked" or task.status == "stale") then
      self.tasks[id] = nil
      table.remove(self.order, index)
      removed = removed + 1
    end
  end
  self:_changed()
  return removed
end

function Queue:snapshot()
  return { state = self.state == "running" and "paused" or self.state, pause_reason = self.pause_reason, order = vim.deepcopy(self.order) }
end

function Queue:load(tasks, snapshot)
  self.tasks, self.order = {}, {}
  local requested_order = vim.deepcopy((snapshot and snapshot.order) or {})
  local present = {}
  for _, task in ipairs(tasks or {}) do
    self.tasks[task.id] = task
    if task.status == "running" or task.status == "waiting_permission" then
      Model.transition(task, "failed", "execution was interrupted by editor shutdown")
      Model.finish_attempt(task, "failed", { error = task.last_error })
    end
  end
  for _, id in ipairs(requested_order) do
    if self.tasks[id] and not present[id] then self.order[#self.order + 1], present[id] = id, true end
  end
  for _, task in ipairs(tasks or {}) do
    if not present[task.id] then self.order[#self.order + 1], present[task.id] = task.id, true end
  end
  self.state = snapshot and snapshot.state or "idle"
  if self.state == "running" then self.state = "paused" end
  self.pause_reason = snapshot and snapshot.pause_reason
end

return Queue

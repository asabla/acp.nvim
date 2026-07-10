local Anchor = require("acp_nvim.tasks.anchor")
local Model = require("acp_nvim.tasks.model")
local Queue = require("acp_nvim.tasks.queue")

local Controller = {}
Controller.__index = Controller

local pending_status = { draft = true, queued = true, blocked = true, stale = true }

function Controller.new(opts)
  local self = setmetatable({
    root = assert(opts.root),
    store = assert(opts.store),
    notify = opts.notify,
    listeners = {},
    loading = true,
  }, Controller)
  self.queue = Queue.new({
    failure_policy = opts.queue_config.failure_policy,
    review_policy = opts.queue_config.review_policy,
    executor = assert(opts.execute),
    cancel_executor = opts.cancel,
    validate = function(task) return self:validate(task) end,
    on_change = function() self:_changed() end,
  })
  local tasks, task_error = self.store:load_tasks(self.root)
  local snapshot, queue_error = self.store:load_queue(self.root)
  self.queue:load(tasks, snapshot)
  self.loading = false
  if task_error and self.notify then self.notify(task_error, vim.log.levels.WARN) end
  if queue_error and self.notify then self.notify(queue_error, vim.log.levels.WARN) end
  self:restore_all()
  self:_changed()
  return self
end

function Controller:subscribe(listener) self.listeners[#self.listeners + 1] = listener end
function Controller:touch() self:_changed() end

function Controller:_serializable_tasks()
  local tasks = {}
  for _, task in ipairs(self.queue:list()) do
    local copy = vim.deepcopy(task)
    if copy.anchor then copy.anchor = Anchor.serializable(copy.anchor) end
    tasks[#tasks + 1] = copy
  end
  return tasks
end

function Controller:_changed()
  if not self.loading then
    local ok, err = self.store:save_tasks(self.root, self:_serializable_tasks())
    if not ok and self.notify then self.notify(err, vim.log.levels.ERROR) end
    ok, err = self.store:save_queue(self.root, self.queue:snapshot())
    if not ok and self.notify then self.notify(err, vim.log.levels.ERROR) end
  end
  for _, listener in ipairs(self.listeners) do listener(self) end
end

function Controller:validate(task)
  if not task.anchor then return nil, "task has no anchor" end
  local current = Anchor.current(task.anchor)
  if current.bufnr and task.anchor.extmark_id then return true end
  return Anchor.restore(task.anchor, { label = " ACP " .. task.status })
end

function Controller:restore_all(bufnr)
  for _, task in ipairs(self.queue:list()) do
    if task.anchor and (not bufnr or vim.fs.normalize(vim.api.nvim_buf_get_name(bufnr)) == task.anchor.path) then
      local ok, err = Anchor.restore(task.anchor, { bufnr = bufnr, label = " ACP " .. task.status })
      if not ok and pending_status[task.status] and task.status ~= "stale" then Model.transition(task, "stale", err) end
    end
  end
end

function Controller:create(opts)
  local task = Model.new({
    project_root = self.root,
    anchor = assert(opts.anchor),
    instruction = assert(opts.instruction),
    provider = assert(opts.provider),
    session_policy = opts.session_policy or "new",
    dependencies = opts.dependencies or {},
  })
  local added, err = self.queue:add(task)
  if not added then return nil, err end
  if opts.immediate then
    self.queue:move(task.id, -#self.queue.order)
    if self.queue.state == "paused" or self.queue.state == "idle" then self.queue:resume() end
  end
  return task
end

function Controller:delete(id)
  local task = self.queue:get(id)
  if task and task.anchor then Anchor.detach(task.anchor) end
  return self.queue:delete(id)
end

function Controller:clear_pending()
  for _, task in ipairs(self.queue:list()) do
    if pending_status[task.status] and task.anchor then Anchor.detach(task.anchor) end
  end
  return self.queue:clear_pending()
end

function Controller:reanchor(id, bufnr, range)
  local task = self.queue:get(id)
  if not task then return nil, "unknown task " .. tostring(id) end
  if task.anchor then Anchor.detach(task.anchor) end
  local anchor, err = Anchor.capture(bufnr, range.start_line, range.start_col, range.end_line, range.end_col, { label = " ACP queued" })
  if not anchor then return nil, err end
  task.anchor = anchor
  if task.status == "stale" then Model.transition(task, "queued") end
  self:_changed()
  return task
end

function Controller:update(id, values)
  local task = self.queue:get(id)
  if not task then return nil, "unknown task " .. tostring(id) end
  if values.instruction ~= nil then
    if values.instruction:match("^%s*$") then return nil, "instruction must not be empty" end
    task.instruction = values.instruction
  end
  if values.provider ~= nil then task.provider = values.provider end
  self:_changed()
  return task
end

return Controller

local Anchor = require("acp_nvim.tasks.anchor")
local Model = require("acp_nvim.tasks.model")
local Queue = require("acp_nvim.tasks.queue")
local Context = require("acp_nvim.tasks.context")

local Controller = {}
Controller.__index = Controller

local pending_status = { draft = true, queued = true, blocked = true, stale = true }

local marker_labels = {
  draft = " ACP selection",
  queued = " ACP selection",
  blocked = " ACP blocked",
  stale = " ACP stale",
  running = " ACP running",
  waiting_permission = " ACP waiting permission",
  needs_review = " ACP needs review",
}

function Controller.new(opts)
  local self = setmetatable({
    root = assert(opts.root),
    store = assert(opts.store),
    notify = opts.notify,
    listeners = {},
    contexts = {},
    review_history_limit = opts.review_history_limit or 20,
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
  for _, entry in ipairs((snapshot and snapshot.contexts) or {}) do
    if entry.anchor then self.contexts[#self.contexts + 1] = Context.new(entry.anchor, entry) end
  end
  local migrated = 0
  for index = #self.queue.order, 1, -1 do
    local id = self.queue.order[index]
    local task = self.queue.tasks[id]
    if task and (task.status == "draft" or task.status == "queued" or task.status == "blocked" or task.status == "stale") then
      local anchors = task.anchors or (task.anchor and { task.anchor }) or {}
      for _, anchor in ipairs(anchors) do
        self.contexts[#self.contexts + 1] = Context.new(anchor, { legacy_instruction = task.instruction })
        migrated = migrated + 1
      end
      self.queue.tasks[id] = nil
      table.remove(self.queue.order, index)
    end
  end
  self.loading = false
  if task_error and self.notify then self.notify(task_error, vim.log.levels.WARN) end
  if queue_error and self.notify then self.notify(queue_error, vim.log.levels.WARN) end
  if migrated > 0 and self.notify then
    self.notify(("converted %d legacy queued task selection(s) into harness context; previous per-item instructions were not scheduled"):format(migrated), vim.log.levels.WARN)
  end
  self:restore_all()
  self:prune_review_history(self.review_history_limit, true)
  self:_changed()
  return self
end

function Controller:subscribe(listener) self.listeners[#self.listeners + 1] = listener end
function Controller:touch() self:_changed() end

function Controller:_context_for_anchor(anchor, context_id)
  if context_id and context_id ~= "" then
    for _, entry in ipairs(self.contexts) do
      if entry.id == context_id then return entry, Anchor.current(entry.anchor) end
    end
  end
  local current = Anchor.current(anchor)
  for _, entry in ipairs(self.contexts) do
    if entry.anchor.path == anchor.path then
      local context = Anchor.current(entry.anchor)
      if current.start_line == context.start_line and current.start_col == context.start_col
        and current.end_line == context.end_line and current.end_col == context.end_col then
        return entry, context
      end
    end
  end
end

function Controller:_associate_task_contexts(task)
  task.metadata = task.metadata or {}
  task.metadata.context_ids = task.metadata.context_ids or {}
  for index, anchor in ipairs(task.anchors or (task.anchor and { task.anchor }) or {}) do
    local context = self:_context_for_anchor(anchor)
    task.metadata.context_ids[index] = context and context.id or false
  end
end

function Controller:_sync_task_markers()
  for _, task in ipairs(self.queue:list()) do
    for index, anchor in ipairs(task.anchors or (task.anchor and { task.anchor }) or {}) do
      local context_id = task.metadata and task.metadata.context_ids and task.metadata.context_ids[index]
      local context, current = self:_context_for_anchor(anchor, context_id)
      if context then
        if anchor.extmark_id == context.anchor.extmark_id then
          anchor.extmark_id = nil
        elseif anchor.extmark_id then
          Anchor.detach(anchor)
        end
        anchor.start_line, anchor.start_col = current.start_line, current.start_col
        anchor.end_line, anchor.end_col = current.end_line, current.end_col
        anchor.selected_text = current.text or anchor.selected_text
        anchor.selected_hash = vim.fn.sha256(anchor.selected_text)
      elseif marker_labels[task.status] then
        if anchor.extmark_id then
          local ok = Anchor.set_label(anchor, marker_labels[task.status])
          if not ok then
            anchor.extmark_id = nil
            Anchor.restore(anchor, { label = marker_labels[task.status] })
          end
        else
          Anchor.restore(anchor, { label = marker_labels[task.status] })
        end
      else
        Anchor.detach(anchor)
      end
    end
  end
end

function Controller:consume_task_contexts(task, defer_change)
  task.metadata = task.metadata or {}
  if task.metadata.contexts_consumed then return 0 end
  local used = {}
  for _, id in pairs(task.metadata.context_ids or {}) do
    if id then used[id] = true end
  end
  local removed = 0
  for index = #self.contexts, 1, -1 do
    local entry = self.contexts[index]
    if used[entry.id] then
      Anchor.detach(entry.anchor)
      table.remove(self.contexts, index)
      removed = removed + 1
    end
  end
  task.metadata.contexts_consumed = true
  if not defer_change then self:_changed() end
  return removed
end

function Controller:_consume_unreviewed_completions()
  if self.queue.review_policy ~= "never" then return end
  for _, task in ipairs(self.queue:list()) do
    if task.status == "completed" then self:consume_task_contexts(task, true) end
  end
end

function Controller:_serializable_tasks()
  local tasks = {}
  for _, task in ipairs(self.queue:list()) do
    local copy = vim.deepcopy(task)
    if copy.anchor then copy.anchor = Anchor.serializable(copy.anchor) end
    copy.anchors = {}
    for _, anchor in ipairs(task.anchors or {}) do copy.anchors[#copy.anchors + 1] = Anchor.serializable(anchor) end
    tasks[#tasks + 1] = copy
  end
  return tasks
end

function Controller:_changed()
  self:_consume_unreviewed_completions()
  self:_sync_task_markers()
  if not self.loading then
    local ok, err = self.store:save_tasks(self.root, self:_serializable_tasks())
    if not ok and self.notify then self.notify(err, vim.log.levels.ERROR) end
    local snapshot = self.queue:snapshot()
    snapshot.contexts = {}
    for _, entry in ipairs(self.contexts) do
      local copy = vim.deepcopy(entry); copy.anchor = Anchor.serializable(entry.anchor)
      snapshot.contexts[#snapshot.contexts + 1] = copy
    end
    ok, err = self.store:save_queue(self.root, snapshot)
    if not ok and self.notify then self.notify(err, vim.log.levels.ERROR) end
  end
  for _, listener in ipairs(self.listeners) do listener(self) end
end

function Controller:validate(task)
  local anchors = task.anchors or (task.anchor and { task.anchor }) or {}
  if #anchors == 0 then return nil, "task has no context anchors" end
  for index, anchor in ipairs(anchors) do
    local context_id = task.metadata and task.metadata.context_ids and task.metadata.context_ids[index]
    local context, context_current = self:_context_for_anchor(anchor, context_id)
    if context then
      if not (context_current.bufnr and context.anchor.extmark_id) then
        local ok, err = Anchor.restore(context.anchor, { label = " ACP context" })
        if not ok then return nil, ("context %d is stale: %s"):format(index, err) end
        context_current = Anchor.current(context.anchor)
      end
      anchor.start_line, anchor.start_col = context_current.start_line, context_current.start_col
      anchor.end_line, anchor.end_col = context_current.end_line, context_current.end_col
      anchor.selected_text = context_current.text or anchor.selected_text
      anchor.selected_hash = vim.fn.sha256(anchor.selected_text)
      if anchor.selected_text == "" then return nil, ("context %d is empty after buffer edits"):format(index) end
    else
      local current = Anchor.current(anchor)
      if current.bufnr and anchor.extmark_id and (not current.text or current.text == "") then
        return nil, ("context %d is empty after buffer edits"):format(index)
      end
      if not (current.bufnr and anchor.extmark_id) then
        local ok, err = Anchor.restore(anchor, { label = " ACP run context" })
        if not ok then return nil, ("context %d is stale: %s"):format(index, err) end
      end
    end
  end
  return true
end

function Controller:restore_all(bufnr)
  for _, entry in ipairs(self.contexts) do
    if not bufnr or vim.fs.normalize(vim.api.nvim_buf_get_name(bufnr)) == entry.anchor.path then
      local ok, err = Anchor.restore(entry.anchor, { bufnr = bufnr, label = " ACP context" })
      if ok then entry.status, entry.error = "ready", nil
      else entry.status, entry.error = "stale", tostring(err) end
    end
  end
  for _, task in ipairs(self.queue:list()) do
    local anchors = task.anchors or (task.anchor and { task.anchor }) or {}
    if pending_status[task.status] or task.status == "running" or task.status == "waiting_permission" or task.status == "needs_review" then
      for _, anchor in ipairs(anchors) do
        if not bufnr or vim.fs.normalize(vim.api.nvim_buf_get_name(bufnr)) == anchor.path then
          local ok, err = Anchor.restore(anchor, { bufnr = bufnr, label = " ACP " .. task.status })
          if not ok and pending_status[task.status] and task.status ~= "stale" then Model.transition(task, "stale", err) end
        end
      end
    end
  end
end

function Controller:create(opts)
  local task = Model.new({
    project_root = self.root,
    anchor = assert(opts.anchor),
    anchors = opts.anchors,
    instruction = assert(opts.instruction),
    provider = assert(opts.provider),
    model = opts.model,
    session_policy = opts.session_policy or "new",
    dependencies = opts.dependencies or {},
    metadata = opts.metadata,
  })
  self:_associate_task_contexts(task)
  local added, err = self.queue:add(task)
  if not added then return nil, err end
  if opts.immediate then
    self.queue:move(task.id, -#self.queue.order)
    if self.queue.state == "paused" or self.queue.state == "idle" then self.queue:resume() end
  end
  return task
end

function Controller:add_context(anchor, opts)
  local entry = Context.new(anchor, opts)
  self.contexts[#self.contexts + 1] = entry
  self:_changed()
  return entry
end

function Controller:remove_context(id)
  for index, entry in ipairs(self.contexts) do
    if entry.id == id then Anchor.detach(entry.anchor); table.remove(self.contexts, index); self:_changed(); return entry end
  end
  return nil, "unknown context selection " .. tostring(id)
end

function Controller:move_context(id, delta)
  local index
  for i, entry in ipairs(self.contexts) do if entry.id == id then index = i; break end end
  if not index then return nil, "unknown context selection " .. tostring(id) end
  local target = math.max(1, math.min(#self.contexts, index + delta))
  if target ~= index then local entry = table.remove(self.contexts, index); table.insert(self.contexts, target, entry); self:_changed() end
  return true
end

function Controller:clear_contexts()
  for _, entry in ipairs(self.contexts) do Anchor.detach(entry.anchor) end
  local count = #self.contexts; self.contexts = {}; self:_changed(); return count
end

function Controller:prune_review_history(limit, defer_change)
  limit = limit == nil and self.review_history_limit or limit
  local retained, removed = 0, 0
  for index = #self.queue.order, 1, -1 do
    local id = self.queue.order[index]
    local task = self.queue.tasks[id]
    local record = task and task.result and task.result.change_record
    if record and task.status ~= "needs_review" and id ~= self.queue.active_task_id then
      retained = retained + 1
      if retained > limit then
        for _, anchor in ipairs(task.anchors or {}) do Anchor.detach(anchor) end
        self.queue.tasks[id] = nil
        table.remove(self.queue.order, index)
        removed = removed + 1
      end
    end
  end
  if not defer_change then self:_changed() end
  return removed
end

function Controller:validate_contexts()
  if #self.contexts == 0 then return nil, "no context selections; use :AcpQueue on relevant code first" end
  for index, entry in ipairs(self.contexts) do
    local current = Anchor.current(entry.anchor)
    local ok, err
    if current.bufnr and entry.anchor.extmark_id then
      ok, err = current.text ~= "", current.text == "" and "selected range became empty" or nil
    else ok, err = Anchor.restore(entry.anchor, { label = " ACP context" }) end
    if ok then entry.status, entry.error = "ready", nil
    else entry.status, entry.error = "stale", tostring(err) end
    if not ok then self:_changed(); return nil, ("context %d is stale: %s; re-anchor or remove it before starting"):format(index, err) end
  end
  return true
end

function Controller:create_harness(opts)
  if self.queue.active_task_id then return nil, "a harness run is already active; cancel it before starting another" end
  if self.queue.state == "paused" and self.queue.pause_reason == "task needs review" then
    return nil, "the previous run still needs review; accept it or choose a non-blocking review policy"
  end
  local ok, err = self:validate_contexts(); if not ok then return nil, err end
  local anchors, context_instructions = {}, {}
  for _, entry in ipairs(self.contexts) do
    anchors[#anchors + 1] = Anchor.serializable(entry.anchor)
    context_instructions[#context_instructions + 1] = entry.instruction or ""
  end
  local task = Model.new({
    project_root = self.root, anchor = anchors[1], anchors = anchors,
    instruction = assert(opts.instruction), provider = assert(opts.provider),
    model = opts.model,
    session_policy = opts.session_policy or "new",
    metadata = { context_instructions = context_instructions },
  })
  self:_associate_task_contexts(task)
  local added; added, err = self.queue:add(task); if not added then return nil, err end
  if self.queue.state == "paused" then
    self.queue:resume()
  elseif self.queue.state == "idle" then self.queue:start() end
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
  if values.model ~= nil then task.model = values.model end
  self:_changed()
  return task
end

return Controller

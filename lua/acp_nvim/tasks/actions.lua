local Anchor = require("acp_nvim.tasks.anchor")
local agents = require("acp_nvim.agents")
local input_ui = require("acp_nvim.ui.input")
local queue_ui = require("acp_nvim.ui.queue")
local ReviewManager = require("acp_nvim.review.manager")

local M = {}

local function result(notify, ok, err, success)
  if not ok then notify(err, vim.log.levels.ERROR); return nil, err end
  if success then notify(success) end
  return ok
end

local function find_task(controller, id, statuses)
  if id and id ~= "" then return controller.queue:get(id) end
  if controller.queue.active_task_id then return controller.queue:get(controller.queue.active_task_id) end
  local tasks = controller.queue:list()
  for index = #tasks, 1, -1 do if statuses[tasks[index].status] then return tasks[index] end end
end

function M.start(app, notify)
  local queue = app.tasks().queue
  local ok, err = queue.state == "paused" and queue:resume() or queue:start()
  return result(notify, ok, err, queue.state == "running" and "queue started" or nil)
end

function M.pause(app, notify)
  local ok, err = app.tasks().queue:pause()
  return result(notify, ok, err, "queue paused")
end

function M.resume(app, notify)
  local ok, err = app.tasks().queue:resume()
  return result(notify, ok, err, "queue resumed")
end

function M.cancel(app, notify, id)
  local controller = app.tasks()
  local task = find_task(controller, id, { queued = true, blocked = true, running = true, waiting_permission = true })
  if not task then return result(notify, nil, "no cancellable task") end
  local ok, err = controller.queue:cancel(task.id)
  return result(notify, ok, err, "task cancelled")
end

function M.retry(app, notify, id)
  local controller = app.tasks()
  local task = find_task(controller, id, { failed = true, cancelled = true, completed = true, needs_review = true })
  if not task then return result(notify, nil, "no retryable task") end
  local ok, err = controller.queue:retry(task.id)
  return result(notify, ok, err, "task queued for retry")
end

function M.clear(app, notify)
  local controller, pending = app.tasks(), 0
  for _, task in ipairs(controller.queue:list()) do
    if task.status == "draft" or task.status == "queued" or task.status == "blocked" or task.status == "stale" then pending = pending + 1 end
  end
  if pending == 0 then notify("queue has no pending tasks"); return true end
  vim.ui.select({ "Clear pending tasks", "Keep tasks" }, { prompt = ("Clear %d pending ACP task(s)?"):format(pending) }, function(choice)
    if choice == "Clear pending tasks" then notify(("cleared %d task(s)"):format(controller:clear_pending())) end
  end)
  return true
end

local function jump(task, notify)
  if not task or not task.anchor then notify("task has no anchor", vim.log.levels.ERROR); return end
  vim.cmd.edit(vim.fn.fnameescape(task.anchor.path))
  local ok, err = Anchor.restore(task.anchor, { bufnr = 0, label = " ACP " .. task.status })
  if not ok then notify("cannot jump to stale anchor: " .. err, vim.log.levels.ERROR); return end
  vim.api.nvim_win_set_cursor(0, { task.anchor.start_line + 1, task.anchor.start_col })
end

function M.open(app, notify)
  local controller = app.tasks()
  return queue_ui.open(controller, {
    start = function() M.start(app, notify) end,
    pause = function() M.pause(app, notify) end,
    cancel = function() M.cancel(app, notify) end,
    retry = function(id) if id then M.retry(app, notify, id) end end,
    delete = function(id)
      if not id then return end
      vim.ui.select({ "Delete task", "Keep task" }, { prompt = "Delete selected ACP task?" }, function(choice)
        if choice == "Delete task" then local ok, err = controller:delete(id); result(notify, ok, err, "task deleted") end
      end)
    end,
    move = function(id, delta) if id then local ok, err = controller.queue:move(id, delta); result(notify, ok, err) end end,
    jump = function(id) jump(id and controller.queue:get(id), notify) end,
    edit = function(id)
      local task = id and controller.queue:get(id); if not task then return end
      input_ui.open({ initial = task.instruction, agent = task.provider, agents = agents.names(app.config),
        on_submit = function(instruction) local ok, err = controller:update(id, { instruction = instruction }); result(notify, ok, err, "task updated") end,
      })
    end,
    agent = function(id)
      local task = id and controller.queue:get(id); if not task then return end
      vim.ui.select(agents.names(app.config), { prompt = "ACP agent", default = task.provider }, function(choice)
        if choice then local ok, err = controller:update(id, { provider = choice }); result(notify, ok, err, "task agent updated") end
      end)
    end,
    reanchor = function(id)
      local task = id and controller.queue:get(id); if not task then return end
      vim.cmd.edit(vim.fn.fnameescape(task.anchor.path))
      vim.ui.input({ prompt = "New line range (start,end): ", default = ("%d,%d"):format(task.anchor.start_line + 1, task.anchor.end_line + 1) }, function(value)
        if not value then return end
        local first, last = value:match("^(%d+)%s*,%s*(%d+)$")
        first, last = tonumber(first), tonumber(last)
        if not first or not last or first < 1 or last < first or last > vim.api.nvim_buf_line_count(0) then notify("invalid line range", vim.log.levels.ERROR); return end
        local last_text = vim.api.nvim_buf_get_lines(0, last - 1, last, false)[1] or ""
        local ok, err = controller:reanchor(id, 0, { start_line = first - 1, start_col = 0, end_line = last - 1, end_col = #last_text })
        result(notify, ok, err, "task re-anchored")
      end)
    end,
    approve = function(id)
      if id then
        local ok, err = ReviewManager.new(controller):accept(id)
        if result(notify, ok, err, "task changes accepted") and controller.queue.state == "paused" and controller.queue.pause_reason == "task needs review" then M.resume(app, notify) end
      end
    end,
    transcript = function() app.transcript() end,
  })
end

return M

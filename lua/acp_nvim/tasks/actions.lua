local Anchor = require("acp_nvim.tasks.anchor")
local agents = require("acp_nvim.agents")
local input_ui = require("acp_nvim.ui.input")
local queue_ui = require("acp_nvim.ui.queue")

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
  local controller = app.tasks()
  if #controller.contexts == 0 then return result(notify, nil, "no context selections; use :AcpQueue on relevant code first") end
  input_ui.open({
    title = ("ACP harness instruction · %d context%s"):format(#controller.contexts, #controller.contexts == 1 and "" or "s"),
    agent = app.config.default_agent, agents = agents.names(app.config),
    model = app.config.agents[app.config.default_agent].model, models = agents.models(app.config),
    on_model = function(provider, callback) app.select_model(provider, controller.root, callback) end,
    on_submit = function(instruction, _, provider, model)
      local policy = app.config.queue.session_policy
      local task, err = controller:create_harness({ instruction = instruction, provider = provider, model = model, session_policy = policy })
      result(notify, task, err, task and ("harness started with %d context selections"):format(#task.anchors) or nil)
    end,
  })
  return true
end

function M.pause(app, notify)
  return result(notify, nil, "a harness run is one ACP prompt and cannot be paused; use :AcpTaskCancel to stop it")
end

function M.resume(app, notify)
  return result(notify, nil, "there is no sequential queue to resume; use :AcpQueueStart to run the current context set")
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
  if not ok then return result(notify, nil, err) end
  if controller.queue.state == "paused" or controller.queue.state == "idle" then controller.queue:resume() end
  return result(notify, true, nil, "harness retry started")
end

function M.clear(app, notify)
  local controller = app.tasks()
  local pending = #controller.contexts
  if pending == 0 then notify("context set is already empty"); return true end
  vim.ui.select({ "Clear context set", "Keep contexts" }, { prompt = ("Clear %d ACP context selection(s)?"):format(pending) }, function(choice)
    if choice == "Clear context set" then notify(("cleared %d context selection(s)"):format(controller:clear_contexts())) end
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
    cancel = function() M.cancel(app, notify) end,
    delete = function(id)
      if not id then return end
      local ok, err = controller:remove_context(id)
      result(notify, ok, err, "context removed")
    end,
    move = function(id, delta) if id then local ok, err = controller:move_context(id, delta); result(notify, ok, err) end end,
    jump = function(id)
      local selected; for _, entry in ipairs(controller.contexts) do if entry.id == id then selected = entry; break end end
      jump(selected and { anchor = selected.anchor, status = selected.status }, notify)
    end,
    reanchor = function(id)
      local selected; for _, entry in ipairs(controller.contexts) do if entry.id == id then selected = entry; break end end
      if not selected then return end
      vim.cmd.edit(vim.fn.fnameescape(selected.anchor.path))
      vim.ui.input({ prompt = "New line range (start,end): ", default = ("%d,%d"):format(selected.anchor.start_line + 1, selected.anchor.end_line + 1) }, function(value)
        if not value then return end
        local first, last = value:match("^(%d+)%s*,%s*(%d+)$")
        first, last = tonumber(first), tonumber(last)
        if not first or not last or first < 1 or last < first or last > vim.api.nvim_buf_line_count(0) then notify("invalid line range", vim.log.levels.ERROR); return end
        local last_text = vim.api.nvim_buf_get_lines(0, last - 1, last, false)[1] or ""
        Anchor.detach(selected.anchor)
        local anchor, err = Anchor.capture(0, first - 1, 0, last - 1, #last_text, { label = " ACP context" })
        if not anchor then result(notify, nil, err); return end
        selected.anchor, selected.status, selected.error = anchor, "ready", nil; controller:touch(); notify("context re-anchored")
      end)
    end,
    clear = function() M.clear(app, notify) end,
    transcript = function() app.transcript() end,
  })
end

return M

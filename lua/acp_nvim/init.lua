local config_module = require("acp_nvim.config")
local agents = require("acp_nvim.agents")
local Connection = require("acp_nvim.transport.connection")
local Manager = require("acp_nvim.sessions.manager")
local Transcript = require("acp_nvim.sessions.transcript")
local transcript_ui = require("acp_nvim.ui.transcript")
local Anchor = require("acp_nvim.tasks.anchor")
local Controller = require("acp_nvim.tasks.controller")
local Model = require("acp_nvim.tasks.model")
local Persistence = require("acp_nvim.persistence")
local Actions = require("acp_nvim.tasks.actions")
local Execution = require("acp_nvim.tasks.execution")
local SessionActions = require("acp_nvim.sessions.actions")
local SessionIndex = require("acp_nvim.sessions.index")
local PermissionController = require("acp_nvim.permissions.controller")
local ReviewManager = require("acp_nvim.review.manager")
local review_ui = require("acp_nvim.ui.review")
local input_ui = require("acp_nvim.ui.input")
local queue_ui = require("acp_nvim.ui.queue")

local M = {}
local initial_config = assert(config_module.resolve())
M.config = initial_config
M.state = { connection = nil, sessions = nil, transcript = Transcript.new(), task_controller = nil, session_index = nil, permissions = nil }
transcript_ui.attach(M.state.transcript)

local levels = { trace = 0, debug = 1, info = 2, warn = 3, error = 4 }
local function notify(message, level)
  vim.notify("acp.nvim: " .. message, level or vim.log.levels.INFO)
end
M.notify = notify

function M.sessions_index()
  if not M.state.session_index then
    M.state.session_index = SessionIndex.new(Persistence.new(), { cache_enabled = M.config.transcript_cache })
    if M.state.session_index.load_error then notify(M.state.session_index.load_error, vim.log.levels.WARN) end
  end
  return M.state.session_index
end

function M.permissions()
  if M.state.permissions then return M.state.permissions end
  M.state.permissions = PermissionController.new({
    store = Persistence.new(), transcript = M.state.transcript,
    open_transcript = function() M.transcript() end,
    cancel_task = function() M.task_cancel() end,
    on_state = function(state)
      local controller = M.state.task_controller
      if not controller then return end
      local queue, task = controller.queue, controller.queue:get(controller.queue.active_task_id)
      if not task then return end
      if state == "waiting_permission" and task.status == "running" then
        Model.transition(task, "waiting_permission")
        if queue.state == "running" then queue:pause("waiting for agent permission") end
      elseif state == "running" and task.status == "waiting_permission" then
        Model.transition(task, "running")
        if queue.state == "paused" and queue.pause_reason == "waiting for agent permission" then queue:resume() end
      end
      controller:touch()
    end,
  })
  return M.state.permissions
end

function M.setup(opts)
  local config, err = config_module.resolve(opts)
  if not config then error("acp.nvim: " .. err, 2) end
  M.config = config
  M.apply_mappings()
  return M
end

function M.start(agent_name, callback, start_opts)
  start_opts = start_opts or {}
  if M.state.connection and M.state.connection.process_state ~= "stopped" then
    local err = "an agent connection is already running; use :AcpStop first"
    notify(err, vim.log.levels.ERROR); return nil, err
  end
  local name = agent_name ~= "" and agent_name or M.config.default_agent
  local agent, err = agents.get(M.config, name)
  if not agent then notify(err, vim.log.levels.ERROR); return nil, err end
  local connection
  connection = Connection.new({
    agent_name = agent.name,
    command = agent.command,
    cwd = vim.fn.getcwd(),
    timeout = M.config.request_timeout,
    on_event = function(kind, data)
      if kind == "session_update" and M.state.sessions then M.state.sessions:handle_update(data)
      elseif kind == "error" then
        M.state.transcript:add("error", { text = data.message })
        notify(data.message, vim.log.levels.ERROR)
      elseif kind == "stderr" and levels[M.config.log_level] <= levels.debug then
        M.state.transcript:add("status", { text = "stderr: " .. data.text:gsub("%s+$", "") })
      elseif kind == "exit" and M.state.sessions then
        M.state.sessions:on_connection_exit(data)
        if M.state.permissions then M.state.permissions:clear_all() end
      end
    end,
    on_permission_request = function(params, resolve)
      local session = M.state.sessions and M.state.sessions.sessions[params.sessionId]
      M.permissions():handle(params, resolve, { agent = name, cwd = session and session.cwd or connection.cwd })
    end,
  })
  M.state.connection = connection
  M.state.sessions = Manager.new(connection, M.state.transcript, {
    provider = name, index = M.sessions_index(),
    on_session_end = function(id) if M.state.permissions then M.state.permissions:clear_session(id) end end,
  })
  local ok, start_err = connection:start(function(init_err)
    if init_err then if callback then callback(init_err) end; return end
    if start_opts.create_session == false then
      notify("started " .. name)
      if callback then callback(nil) end
      return
    end
    M.state.sessions:create(connection.cwd, function(session_err, session)
      if session_err then notify(session_err, vim.log.levels.ERROR)
      else
        notify(("started %s session %s"):format(name, session.id))
        transcript_ui.open()
      end
      if callback then callback(session_err, session) end
    end)
  end)
  if not ok then notify(start_err, vim.log.levels.ERROR); return nil, start_err end
  notify("starting " .. name .. "…")
  return true
end

local function wait_until_stopped(callback, attempts)
  attempts = attempts or 0
  if not M.state.connection or M.state.connection.process_state == "stopped" then callback(); return end
  if attempts >= 100 then callback("timed out waiting for the previous agent to stop"); return end
  vim.defer_fn(function() wait_until_stopped(callback, attempts + 1) end, 20)
end

function M.ensure_connection(agent_name, callback)
  local connection = M.state.connection
  if connection and connection.process_state == "running" and connection.initialization_state == "initialized" and connection.agent_name == agent_name then
    callback(nil); return
  end
  if connection and connection.process_state == "running" and connection.initialization_state == "initializing" and connection.agent_name == agent_name then
    local attempts = 0
    local function await_initialization()
      attempts = attempts + 1
      if connection.initialization_state == "initialized" then callback(nil)
      elseif connection.initialization_state == "failed" or connection.process_state == "stopped" then callback(connection.last_error or "agent initialization failed")
      elseif attempts >= 150 then callback("timed out waiting for agent initialization")
      else vim.defer_fn(await_initialization, 20) end
    end
    await_initialization()
    return
  end
  local function start()
    local ok, err = M.start(agent_name, callback, { create_session = false })
    if not ok then callback(err) end
  end
  if connection and connection.process_state ~= "stopped" then
    local ok, err = M.stop()
    if not ok then callback(err); return end
    wait_until_stopped(function(stop_err) if stop_err then callback(stop_err) else start() end end)
  else start() end
end

function M.select_model(agent_name, project_root, callback)
  M.ensure_connection(agent_name, function(connection_error)
    if connection_error then callback(connection_error); return end
    local function select_option()
      local options, options_error = M.state.sessions:model_options()
      if not options then callback(options_error); return end
      vim.ui.select(options, {
        prompt = "ACP model",
        format_item = function(option)
          return ("%s%s%s"):format(
            option.name,
            option.current and " (current)" or "",
            option.description and " — " .. option.description or ""
          )
        end,
      }, function(choice)
        if choice then callback(nil, { value = choice.value, name = choice.name }) end
      end)
    end
    local current = M.state.sessions:active()
    if current and current.status == "ready" and vim.fs.normalize(current.cwd) == vim.fs.normalize(project_root) then
      select_option(); return
    end
    M.state.sessions:create(project_root, function(session_error)
      if session_error then callback(session_error); return end
      select_option()
    end)
  end)
end

local function controller_root()
  local path = vim.api.nvim_buf_get_name(0)
  return Persistence.project_root(path ~= "" and path or vim.fn.getcwd())
end

function M.tasks(path)
  local root = path and Persistence.project_root(path) or controller_root()
  if M.state.task_controller and M.state.task_controller.root == root then return M.state.task_controller end
  local controller
  controller = Controller.new({
    root = root,
    store = Persistence.new({ project_state_enabled = M.config.persistence.project_state }),
    queue_config = M.config.queue,
    review_history_limit = M.config.review.max_history,
    notify = notify,
    execute = function(task, done)
      M.execute_task(task, function(err, result)
        done(err, result)
        controller:prune_review_history()
        if task.status == "needs_review" then
          local mapping = M.config.mappings.review
          notify(mapping and ("task needs review; use %s or :AcpReview"):format(mapping) or "task needs review; use :AcpReview")
        end
      end)
    end,
    cancel = function() return M.cancel() end,
  })
  M.state.task_controller = controller
  return controller
end

function M.execute_task(task, done)
  return Execution.run(M, task, done)
end

function M.capture_range(bufnr, line1, line2)
  local last = vim.api.nvim_buf_get_lines(bufnr, line2 - 1, line2, false)[1] or ""
  return Anchor.capture(bufnr, line1 - 1, 0, line2 - 1, #last, { label = " ACP selection" })
end

local function open_anchor_input(anchor)
  local controller = M.tasks(anchor.path)
  local names = agents.names(M.config)
  local filename = vim.fn.fnamemodify(anchor.path, ":t")
  input_ui.open({
    title = ("ACP instruction for %s:%d-%d"):format(filename, anchor.start_line + 1, anchor.end_line + 1),
    actions = { "run", "context" },
    action = M.config.default_action,
    agent = M.config.default_agent,
    agents = names,
    model = M.config.agents[M.config.default_agent].model,
    models = agents.models(M.config),
    on_model = function(provider, callback) M.select_model(provider, controller.root, callback) end,
    on_cancel = function() Anchor.detach(anchor) end,
    on_submit = function(instruction, action, provider, model)
      if action == "context" then
        local restored, restore_error = Anchor.restore(anchor, { label = " ACP context" })
        if not restored then notify(restore_error, vim.log.levels.ERROR); Anchor.detach(anchor); return end
        controller:add_context(anchor, { instruction = instruction:match("^%s*$") and nil or instruction })
        notify(("context added (%d selected range%s)"):format(
          #controller.contexts,
          #controller.contexts == 1 and "" or "s"
        ))
        queue_ui.render()
        return
      end
      local task_anchors, context_instructions = { anchor }, { "" }
      for _, context in ipairs(controller.contexts) do
        task_anchors[#task_anchors + 1] = Anchor.serializable(context.anchor)
        context_instructions[#context_instructions + 1] = context.instruction or ""
      end
      local task, create_error = controller:create({
        anchor = anchor, anchors = task_anchors, instruction = instruction, provider = provider,
        model = model,
        session_policy = M.config.immediate_session_policy, immediate = true,
        metadata = { primary_context = true, context_instructions = context_instructions },
      })
      if not task then notify(create_error, vim.log.levels.ERROR); Anchor.detach(anchor); return end
      notify("task started")
      queue_ui.render()
    end,
  })
  return true
end

function M.open_task_input(range)
  local anchor, err = M.capture_range(range.bufnr, range.line1, range.line2)
  if not anchor then notify(err, vim.log.levels.ERROR); return nil, err end
  return open_anchor_input(anchor)
end

function M.act_range(bufnr, line1, line2) return M.open_task_input({ bufnr = bufnr, line1 = line1, line2 = line2 }) end
function M.queue_range(bufnr, line1, line2)
  local last = vim.api.nvim_buf_get_lines(bufnr, line2 - 1, line2, false)[1] or ""
  local anchor, err = Anchor.capture(bufnr, line1 - 1, 0, line2 - 1, #last, { label = " ACP context" })
  if not anchor then notify(err, vim.log.levels.ERROR); return nil, err end
  local controller = M.tasks(anchor.path)
  controller:add_context(anchor)
  notify(("context added (%d selected range%s)"):format(#controller.contexts, #controller.contexts == 1 and "" or "s"))
  queue_ui.render()
  return true
end

local pending_operator
function M.operator_act() pending_operator = "run"; vim.go.operatorfunc = "v:lua.require'acp_nvim'.operator_callback"; return "g@" end
function M.operator_queue() pending_operator = "queue"; vim.go.operatorfunc = "v:lua.require'acp_nvim'.operator_callback"; return "g@" end
function M.operator_callback(kind)
  local start_mark, end_mark = vim.api.nvim_buf_get_mark(0, "["), vim.api.nvim_buf_get_mark(0, "]")
  local start_line, start_col, end_line, end_col = start_mark[1] - 1, start_mark[2], end_mark[1] - 1, end_mark[2] + 1
  if kind == "line" then start_col = 0; end_col = #(vim.api.nvim_buf_get_lines(0, end_line, end_line + 1, false)[1] or "") end
  local anchor, err = Anchor.capture(0, start_line, start_col, end_line, end_col, { label = pending_operator == "queue" and " ACP context" or " ACP draft" })
  if not anchor then notify(err, vim.log.levels.ERROR); return end
  local action = pending_operator; pending_operator = nil
  if action == "queue" then
    local controller = M.tasks(anchor.path); controller:add_context(anchor)
    notify(("context added (%d selected range%s)"):format(#controller.contexts, #controller.contexts == 1 and "" or "s"))
    queue_ui.render(); return
  end
  open_anchor_input(anchor)
end

function M.queue_start() return Actions.start(M, notify) end
function M.queue_pause() return Actions.pause(M, notify) end
function M.queue_resume() return Actions.resume(M, notify) end
function M.queue_clear() return Actions.clear(M, notify) end
function M.task_cancel(id) return Actions.cancel(M, notify, id) end
function M.task_retry(id) return Actions.retry(M, notify, id) end
function M.queue_open() return Actions.open(M, notify) end
M.context_range = M.queue_range
M.context_open = M.queue_open
M.run_context = M.queue_start
M.operator_context = M.operator_queue
function M.sessions_open() return SessionActions.open(M) end
function M.session_new(provider)
  provider = provider or M.config.default_agent
  local connection = M.state.connection
  if connection and connection.process_state == "running" and connection.initialization_state == "initialized" and connection.agent_name == provider then
    return M.state.sessions:create(Persistence.project_root(), function(err, session)
      if err then notify(err, vim.log.levels.ERROR) else notify("new session " .. session.id) end
    end)
  end
  return M.start(provider)
end
function M.session_load()
  return SessionActions.choose(M, "Load ACP session", function(entry) if entry then SessionActions.load(M, entry) end end)
end
function M.session_resume()
  return SessionActions.choose(M, "Resume ACP session", function(entry) if entry then SessionActions.resume(M, entry) end end)
end
function M.session_delete_local()
  return SessionActions.choose(M, "Remove local ACP session", function(entry)
    if not entry then return end
    local ok, err = M.sessions_index():remove(entry.provider, entry.session_id)
    if not ok then notify(err, vim.log.levels.ERROR) else notify("local session entry removed") end
  end)
end

local function review_actions(manager)
  return {
    accept = function(task)
      local ok, err = manager:accept(task.id)
      if not ok then notify(err, vim.log.levels.ERROR) else notify("task changes accepted"); review_ui.render() end
    end,
    needs_changes = function(task)
      local ok, err = manager:needs_changes(task.id)
      if not ok then notify(err, vim.log.levels.ERROR) else notify("task marked as needing changes; rerun it or create a follow-up"); review_ui.render() end
    end,
    revert = function(task)
      vim.ui.select({ "Safely revert task changes", "Keep changes" }, { prompt = "Revert only if no later changes would be lost?" }, function(choice)
        if choice ~= "Safely revert task changes" then return end
        manager:revert(task.id, function(err, conflicts)
          if err then notify(err .. (#conflicts > 0 and ": " .. table.concat(conflicts, ", ") or ""), vim.log.levels.ERROR)
          else notify("task changes reverted safely"); review_ui.render() end
        end)
      end)
    end,
    transcript = function() M.transcript() end,
    retry = function(task) M.task_retry(task.id) end,
    followup = function(task)
      vim.ui.input({ prompt = "Follow-up instruction: " }, function(instruction)
        if not instruction or instruction:match("^%s*$") then return end
        local anchors = vim.deepcopy(task.anchors or (task.anchor and { task.anchor }) or {})
        if #anchors == 0 then notify("cannot create follow-up: task has no code context", vim.log.levels.ERROR); return end
        local created, err = M.tasks(anchors[1].path):create({
          anchor = anchors[1], anchors = anchors, instruction = instruction, provider = task.provider, model = task.model,
          session_policy = task.session_policy, immediate = true,
        })
        if not created then notify(err, vim.log.levels.ERROR) else notify("follow-up harness started") end
      end)
    end,
  }
end

function M.review_open(mode, id)
  local manager = ReviewManager.new(M.state.task_controller or M.tasks())
  local tasks
  if mode == "task" then
    local task, err = manager:get(id ~= "" and id or nil)
    if not task then notify(err, vim.log.levels.ERROR); return nil, err end
    tasks = { task }
  elseif mode == "queue" then tasks = manager:list(false)
  else
    local task = manager:latest()
    if not task then local err = "no task change record is available"; notify(err, vim.log.levels.ERROR); return nil, err end
    tasks = { task }
  end
  return review_ui.open(manager, tasks, review_actions(manager))
end

function M.apply_mappings()
  local mappings = M.config.mappings
  if mappings.act then vim.keymap.set("x", mappings.act, ":<C-U>'<,'>AcpAct<CR>", { desc = "Act on selected code" }) end
  if mappings.context then vim.keymap.set("x", mappings.context, ":<C-U>'<,'>AcpContext<CR>", { desc = "Add selected ACP context" }) end
  if mappings.queue then vim.keymap.set("x", mappings.queue, ":<C-U>'<,'>AcpQueue<CR>", { desc = "Add selected ACP context" }) end
  if mappings.open_context then vim.keymap.set("n", mappings.open_context, "<Cmd>AcpContextOpen<CR>", { desc = "Open ACP context" }) end
  if mappings.open_queue then vim.keymap.set("n", mappings.open_queue, "<Cmd>AcpQueueOpen<CR>", { desc = "Open ACP context" }) end
  if mappings.run then vim.keymap.set("n", mappings.run, "<Cmd>AcpRun<CR>", { desc = "Run ACP harness" }) end
  if mappings.start_queue then vim.keymap.set("n", mappings.start_queue, "<Cmd>AcpQueueStart<CR>", { desc = "Run ACP harness" }) end
  if mappings.cancel_task then vim.keymap.set("n", mappings.cancel_task, "<Cmd>AcpTaskCancel<CR>", { desc = "Cancel ACP task" }) end
  if mappings.review then vim.keymap.set("n", mappings.review, "<Cmd>AcpReview<CR>", { desc = "Review latest ACP task" }) end
end

function M.prompt(text, callback)
  if not M.state.sessions then local err = "no ACP connection; run :AcpStart first"; notify(err, vim.log.levels.ERROR); return nil, err end
  local id, err = M.state.sessions:prompt(text, callback)
  if not id then notify(err, vim.log.levels.ERROR); return nil, err end
  transcript_ui.open()
  return id
end

function M.cancel()
  if not M.state.sessions then local err = "no ACP connection; run :AcpStart first"; notify(err, vim.log.levels.ERROR); return nil, err end
  local ok, err = M.state.sessions:cancel()
  if not ok then notify(err, vim.log.levels.ERROR); return nil, err end
  notify("cancellation requested")
  return true
end

function M.stop()
  local connection = M.state.connection
  if not connection or connection.process_state == "stopped" then
    local err = "no running ACP connection"; notify(err, vim.log.levels.ERROR); return nil, err
  end
  local ok, err = connection:stop()
  if not ok then notify(err, vim.log.levels.ERROR); return nil, err end
  notify("stopping " .. connection.agent_name .. "…")
  return true
end

function M.transcript() return transcript_ui.open() end
function M.status() return require("acp_nvim.ui.status").format(M.state) end

return M

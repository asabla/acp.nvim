local Config = require("acp_nvim.config")
local Store = require("acp_nvim.context.store")
local Prompt = require("acp_nvim.context.prompt")
local Manager = require("acp_nvim.sessions.manager")
local Workspace = require("acp_nvim.workspace")
local Input = require("acp_nvim.ui.input")

local M = { _state = nil }

local function notify_error(message) vim.notify("acp.nvim: " .. message, vim.log.levels.ERROR) end

local function close_views(state)
  if not state then return end
  if state.context_layout and not state.context_layout.closed then state.context_layout:close() end
  if state.session_picker and not state.session_picker.closed then state.session_picker:close() end
  for _, view in pairs(state.session_views or {}) do
    if view and not view.closed then view:close() end
  end
end

local function ensure()
  if not M._state then M.setup({}) end
  return M._state
end

local function visual_range()
  local first, last = vim.fn.line("v"), vim.fn.line(".")
  return math.min(first, last), math.max(first, last)
end

local function input(state, prompt, default, callback)
  Input.open(vim.tbl_extend("force", vim.deepcopy(state.config.input), {
    prompt = prompt,
    default = default or "",
  }), callback)
end

function M.setup(opts)
  local config, err = Config.resolve(opts)
  if not config then error("acp.nvim: " .. err, 2) end
  if M._state then
    close_views(M._state)
    if M._state.manager then M._state.manager:stop() end
  end
  for _, mapping in ipairs(M._mappings or {}) do pcall(vim.keymap.del, mapping.mode, mapping.lhs) end
  M._mappings = {}
  local state = {
    config = config,
    store = Store.new(),
    instruction = "",
    session_bufs = {},
    session_views = {},
    permissions = {},
    reconciled = {},
  }
  state.present_permission = function(session_id)
    local pending = state.permissions[session_id]
    if not pending then return vim.notify("acp.nvim: this session has no pending permission", vim.log.levels.INFO) end
    local params, reply = pending.params, pending.reply
    vim.ui.select(params.options or {}, {
      prompt = params.toolCall and params.toolCall.title or "ACP permission",
      format_item = function(item) return item.name or item.kind or item.optionId end,
    }, function(choice)
      state.permissions[session_id] = nil
      if choice then reply({ outcome = { outcome = "selected", optionId = choice.optionId } })
      else reply({ outcome = { outcome = "cancelled" } }) end
    end)
  end
  state.manager = Manager.new(config, {
    on_change = function()
      vim.schedule(function()
        for id in pairs(state.session_bufs) do require("acp_nvim.ui.session").render(state, id) end
        require("acp_nvim.ui.dashboard").render(state)
      end)
    end,
    on_permission = function(params, reply)
      state.permissions[params.sessionId] = { params = params, reply = reply }
      if config.permission_presentation == "auto" then vim.schedule(function() state.present_permission(params.sessionId) end)
      else vim.notify("ACP session " .. tostring(params.sessionId) .. " is waiting for permission; press p in its transcript") end
    end,
    on_diff = function(diff)
      local fingerprint = vim.fn.sha256((diff.oldText or "") .. "\0" .. (diff.newText or ""))
      if state.reconciled[diff.path] ~= fingerprint then
        state.reconciled[diff.path] = fingerprint
        require("acp_nvim.buffers.reconcile").reconcile(diff)
      end
    end,
  })
  local function send(select_session)
    local contexts, freeze_error = state.store:freeze_staged()
    if not contexts then return notify_error(freeze_error) end
    local paths = {}; for _, context in ipairs(contexts) do paths[#paths + 1] = context.path end
    local workspace, workspace_error = Workspace.resolve(paths, vim.fn.getcwd())
    if not workspace then return notify_error(workspace_error) end
    local function enqueue(session_id, message)
      local callback = function(queue_error, queued_session_id)
        vim.schedule(function()
          if queue_error then return notify_error(queue_error) end
          local ids = {}; for _, context in ipairs(contexts) do ids[#ids + 1] = context.id end
          state.store:consume(ids); state.instruction = ""
          require("acp_nvim.ui.context").render(state, { skip_capture = true })
          if state.context_layout and not state.context_layout.closed then state.context_layout:close() end
          local _, open_error = require("acp_nvim.ui.session").open(state, queued_session_id)
          if open_error then notify_error(open_error) end
        end)
      end
      if session_id then state.manager:enqueue_to(session_id, message, callback)
      else state.manager:enqueue(message, callback) end
    end
    local function submit()
      local instruction = state.instruction
      local prompt, prompt_error = Prompt.build(instruction, contexts, workspace)
      if not prompt then return notify_error(prompt_error) end
      local message = { instruction = instruction, prompt = prompt, contexts = contexts, workspace = workspace }
      if not select_session then return enqueue(nil, message) end
      local picker, picker_error = require("acp_nvim.ui.dashboard").select(state, workspace, function(session_id)
        enqueue(session_id, message)
      end)
      if not picker and picker_error then notify_error(picker_error) end
    end
    if state.instruction:match("^%s*$") then
      input(state, "Overall instruction", state.instruction, function(value)
        if value == nil then return end
        if value:match("^%s*$") then return notify_error("an overall instruction is required") end
        state.instruction = value
        require("acp_nvim.ui.context").render(state, { skip_capture = true })
        submit()
      end)
    else submit() end
  end
  state.send = function() send(false) end
  state.send_to_session = function() send(true) end
  M._state = state
  local actions = {
    add_context = {
      normal = function() local line = vim.api.nvim_win_get_cursor(0)[1]; M.add_context(0, line, line) end,
      visual = function()
        local buf, first, last = vim.api.nvim_get_current_buf(), visual_range()
        vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false); M.add_context(buf, first, last)
      end,
    },
    add_context_with_instruction = {
      normal = function() local line = vim.api.nvim_win_get_cursor(0)[1]; M.add_context_with_instruction(0, line, line) end,
      visual = function()
        local buf, first, last = vim.api.nvim_get_current_buf(), visual_range()
        vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false); M.add_context_with_instruction(buf, first, last)
      end,
    },
    remove_context = {
      normal = function() local line = vim.api.nvim_win_get_cursor(0)[1]; M.remove_context(0, line, line) end,
      visual = function()
        local buf, first, last = vim.api.nvim_get_current_buf(), visual_range()
        vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false); M.remove_context(buf, first, last)
      end,
    },
    open_context = { normal = M.open_context, visual = M.open_context },
    open_sessions = { normal = M.open_sessions, visual = M.open_sessions },
  }
  for name, lhs in pairs(config.mappings) do
    if lhs then
      vim.keymap.set("n", lhs, actions[name].normal, { desc = "ACP " .. name:gsub("_", " ") })
      vim.keymap.set("x", lhs, actions[name].visual, { desc = "ACP " .. name:gsub("_", " ") })
      M._mappings[#M._mappings + 1] = { mode = "n", lhs = lhs }; M._mappings[#M._mappings + 1] = { mode = "x", lhs = lhs }
    end
  end
  local group = vim.api.nvim_create_augroup("acp_nvim", { clear = true })
  vim.api.nvim_create_autocmd("VimLeavePre", { group = group, callback = function() if state.manager then state.manager:stop() end end })
  return M
end

function M.add_context(buf, first, last)
  local state = ensure(); local _, err = state.store:add(buf == 0 and vim.api.nvim_get_current_buf() or buf, first, last)
  if err then notify_error(err) end
end

function M.add_context_with_instruction(buf, first, last)
  local state = ensure(); buf = buf == 0 and vim.api.nvim_get_current_buf() or buf
  input(state, "Context instruction", "", function(value)
    if value == nil then return end
    local _, err = state.store:add(buf, first, last, value); if err then notify_error(err) end
  end)
end

function M.remove_context(buf, first, last)
  local state = ensure(); buf = buf == 0 and vim.api.nvim_get_current_buf() or buf
  local removed = state.store:remove_range(buf, first, last)
  if removed == 0 then vim.notify("acp.nvim: no context intersects this range", vim.log.levels.INFO) end
  require("acp_nvim.ui.context").render(state, { skip_capture = true })
  return removed
end

function M.open_context()
  local view, err = require("acp_nvim.ui.context").open(ensure())
  if not view and err then notify_error(err) end
  return view
end
function M.open_sessions()
  local state = ensure()
  local workspace, workspace_error = Workspace.current()
  if not workspace then return notify_error(workspace_error) end
  local view, err = require("acp_nvim.ui.dashboard").open(state, workspace)
  if not view and err then notify_error(err) end
  return view
end
function M._reset()
  if M._state then
    close_views(M._state)
    if M._state.manager then M._state.manager:stop() end
  end
  M._state = nil
end

return M

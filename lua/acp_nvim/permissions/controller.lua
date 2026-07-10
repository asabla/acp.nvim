local default_ui = require("acp_nvim.ui.permission")

local Controller = {}
Controller.__index = Controller

local function option(params, kinds)
  for _, kind in ipairs(kinds) do
    for _, candidate in ipairs(params.options or {}) do if candidate.kind == kind then return candidate end end
  end
end

local function details(params, context)
  local tool = params.toolCall or {}
  local raw = tool.rawInput or {}
  local files = {}
  for _, location in ipairs(tool.locations or {}) do if location.path then files[#files + 1] = location.path end end
  if type(raw.path) == "string" then files[#files + 1] = raw.path end
  return {
    agent = context.agent, session_id = params.sessionId,
    tool_name = tool.title or tool.name or tool.toolCallId or "unknown tool",
    operation = tool.kind or raw.operation or "unknown",
    command = raw.command or raw.cmd,
    cwd = context.cwd, files = files,
    rationale = tool.rationale or raw.rationale or raw.reason,
    tool_call_id = tool.toolCallId,
  }
end

local function sensitive(request)
  if request.operation == "delete" then return true end
  local command = tostring(request.command or ""):lower()
  return command:find("rm%s", 1) or command:find("sudo", 1, true) or command:find("curl", 1, true) and command:find("|", 1, true)
end

local function signature(request)
  return table.concat({ request.tool_name or "", request.operation or "", request.command or "" }, "\0")
end

function Controller.new(opts)
  local history = opts.store:load_global("permissions", {})
  return setmetatable({
    store = opts.store, transcript = opts.transcript, ui = opts.ui or default_ui,
    on_state = opts.on_state, cancel_task = opts.cancel_task, open_transcript = opts.open_transcript,
    decisions = {}, history = history,
  }, Controller)
end

function Controller:_record(request, decision)
  self.history[#self.history + 1] = {
    timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"), agent = request.agent, session_id = request.session_id,
    tool_name = request.tool_name, operation = request.operation, cwd = request.cwd,
    files = request.files, rationale = request.rationale, decision = decision,
  }
  while #self.history > 100 do table.remove(self.history, 1) end
  self.store:save_global("permissions", self.history)
end

function Controller:handle(params, resolve, context)
  local request = details(params, context)
  request.allow_once_available = option(params, { "allow_once" }) ~= nil
  request.deny_once_available = option(params, { "reject_once" }) ~= nil
  self.transcript:add("permission", { text = request.tool_name, permission = vim.deepcopy(request), session_id = request.session_id })
  if self.on_state then self.on_state("waiting_permission", request) end
  local session = self.decisions[request.session_id]
  local allowed = session and session[signature(request)]
  local allow_option = option(params, { "allow_once" })
  if allowed and allow_option and not sensitive(request) then
    self:_record(request, "allow_session_auto")
    resolve(allow_option.optionId, "selected")
    if self.on_state then self.on_state("running", request) end
    return
  end
  local function finish(decision, selected, remember, cancel)
    if remember and selected and not sensitive(request) then
      self.decisions[request.session_id] = self.decisions[request.session_id] or {}
      self.decisions[request.session_id][signature(request)] = true
    end
    if not selected then
      decision = decision .. "_unsupported"
      self.transcript:add("error", {
        text = "Agent did not offer a one-shot permission option; permanent permission choices are not used",
        session_id = request.session_id,
      })
    end
    self:_record(request, decision)
    if selected then resolve(selected.optionId, "selected") else resolve(nil, "cancelled") end
    if cancel and self.cancel_task then self.cancel_task() end
    if self.on_state then self.on_state(cancel and "cancelled" or "running", request) end
  end
  self.ui.open(request, {
    allow_once = function() finish("allow_once", option(params, { "allow_once" })) end,
    allow_session = function() finish("allow_session", option(params, { "allow_once" }), true) end,
    deny = function() finish("deny", option(params, { "reject_once" })) end,
    deny_cancel = function() finish("deny_cancel", option(params, { "reject_once" }), false, true) end,
    transcript = function() if self.open_transcript then self.open_transcript() end end,
  })
end

function Controller:clear_session(session_id) self.decisions[session_id] = nil end
function Controller:clear_all() self.decisions = {} end

return Controller

local M = {}

local defaults = {
  agents = {
    opencode = { command = { "opencode", "acp" } },
    codex = { command = { "pnpm", "dlx", "@agentclientprotocol/codex-acp" } },
  },
  default_agent = "opencode",
  default_action = "context",
  log_level = "warn",
  request_timeout = 30000,
  immediate_session_policy = "new",
  reload_changed_buffers = false,
  transcript_cache = true,
  session_picker = false,
  prompt = {
    scope = "selection",
    extra_instructions = "",
    transform = false,
  },
  persistence = {
    project_state = false,
  },
  review = {
    max_history = 20,
  },
  queue = {
    review_policy = "after_each",
    session_policy = "new",
  },
  mappings = {
    act = false,
    context = false,
    queue = false,
    open_context = false,
    open_queue = false,
    run = false,
    start_queue = false,
    cancel_task = false,
    review = false,
  },
}

local valid_levels = { trace = true, debug = true, info = true, warn = true, error = true }

local function validate_command(name, command)
  if type(command) ~= "table" or #command == 0 then
    return nil, ("agents.%s.command must be a non-empty list of strings"):format(name)
  end
  for i, value in ipairs(command) do
    if type(value) ~= "string" or value == "" then
      return nil, ("agents.%s.command[%d] must be a non-empty string"):format(name, i)
    end
  end
  return true
end

function M.resolve(opts)
  if opts ~= nil and type(opts) ~= "table" then
    return nil, "setup options must be a table"
  end
  local config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
  if type(config.agents) ~= "table" then
    return nil, "agents must be a table"
  end
  for name, agent in pairs(config.agents) do
    if type(name) ~= "string" or type(agent) ~= "table" then
      return nil, "each agent must be a named table"
    end
    local ok, err = validate_command(name, agent.command)
    if not ok then return nil, err end
    if agent.model ~= nil and (type(agent.model) ~= "string" or agent.model == "") then
      return nil, ("agents.%s.model must be a non-empty string when set"):format(name)
    end
  end
  if type(config.default_agent) ~= "string" or not config.agents[config.default_agent] then
    return nil, ("default_agent %q is not configured"):format(tostring(config.default_agent))
  end
  if config.default_action ~= "context" and config.default_action ~= "run" then
    return nil, "default_action must be 'context' or 'run'"
  end
  if not valid_levels[config.log_level] then
    return nil, ("invalid log_level %q"):format(tostring(config.log_level))
  end
  if type(config.request_timeout) ~= "number" or config.request_timeout <= 0 then
    return nil, "request_timeout must be a positive number"
  end
  if type(config.queue) ~= "table" then return nil, "queue must be a table" end
  if config.queue.concurrency ~= nil and config.queue.concurrency ~= 1 then return nil, "queue.concurrency, when set for compatibility, must be 1" end
  if config.queue.failure_policy ~= nil and config.queue.failure_policy ~= "pause" then return nil, "queue.failure_policy, when set for compatibility, must be 'pause'" end
  if config.queue.review_policy == "none" then config.queue.review_policy = "never" end
  if config.queue.review_policy ~= "after_each" and config.queue.review_policy ~= "after_queue" and config.queue.review_policy ~= "never" then
    return nil, "queue.review_policy must be 'after_each', 'after_queue', or 'never'"
  end
  if config.queue.session_policy == "new_per_task" then config.queue.session_policy = "new" end
  if config.queue.session_policy ~= "new" and config.queue.session_policy ~= "current" then
    return nil, "queue.session_policy must be 'new' or 'current'"
  end
  if config.immediate_session_policy ~= "new" and config.immediate_session_policy ~= "current" then
    return nil, "immediate_session_policy must be 'new' or 'current'"
  end
  if type(config.reload_changed_buffers) ~= "boolean" then return nil, "reload_changed_buffers must be boolean" end
  if type(config.transcript_cache) ~= "boolean" then return nil, "transcript_cache must be boolean" end
  if type(config.prompt) ~= "table" then return nil, "prompt must be a table" end
  if config.prompt.scope ~= "selection" and config.prompt.scope ~= "related" then
    return nil, "prompt.scope must be 'selection' or 'related'"
  end
  if type(config.prompt.extra_instructions) ~= "string" then return nil, "prompt.extra_instructions must be a string" end
  if config.prompt.transform ~= false and type(config.prompt.transform) ~= "function" then
    return nil, "prompt.transform must be false or a function"
  end
  if type(config.persistence) ~= "table" or type(config.persistence.project_state) ~= "boolean" then
    return nil, "persistence.project_state must be boolean"
  end
  if type(config.review) ~= "table" or type(config.review.max_history) ~= "number"
    or config.review.max_history < 0 or config.review.max_history % 1 ~= 0 then
    return nil, "review.max_history must be a non-negative integer"
  end
  if config.session_picker ~= false and type(config.session_picker) ~= "function" then
    return nil, "session_picker must be false or a function"
  end
  if type(config.mappings) ~= "table" then return nil, "mappings must be a table" end
  for name, lhs in pairs(config.mappings) do
    if lhs ~= false and (type(lhs) ~= "string" or lhs == "") then
      return nil, ("mappings.%s must be false or a non-empty string"):format(name)
    end
  end
  return config
end

M.defaults = defaults
return M

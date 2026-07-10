local M = {}

local defaults = {
  agents = {
    opencode = { command = { "opencode", "acp" } },
    codex = { command = { "npx", "-y", "@agentclientprotocol/codex-acp" } },
  },
  default_agent = "opencode",
  log_level = "warn",
  request_timeout = 30000,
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
  end
  if type(config.default_agent) ~= "string" or not config.agents[config.default_agent] then
    return nil, ("default_agent %q is not configured"):format(tostring(config.default_agent))
  end
  if not valid_levels[config.log_level] then
    return nil, ("invalid log_level %q"):format(tostring(config.log_level))
  end
  if type(config.request_timeout) ~= "number" or config.request_timeout <= 0 then
    return nil, "request_timeout must be a positive number"
  end
  return config
end

M.defaults = defaults
return M

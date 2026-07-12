local harnesses = require("acp_nvim.harnesses")

local defaults = {
  harness = "opencode",
  model = nil,
  session_policy = "reuse",
  permission_presentation = "auto",
  idle_timeout = 300000,
  request_timeout = 30000,
  input = {
    width = 80,
    max_height = 0.8,
  },
  ui = {
    backend = "native",
    telescope = {},
  },
  mappings = {
    add_context = false,
    add_context_with_instruction = false,
    remove_context = false,
    open_context = false,
    open_sessions = false,
  },
}

local M = {}

function M.resolve(opts)
  if opts ~= nil and type(opts) ~= "table" then return nil, "setup options must be a table" end
  local config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
  if not harnesses.get(config.harness) then return nil, ("unknown harness %q"):format(tostring(config.harness)) end
  if config.model ~= nil and (type(config.model) ~= "string" or config.model == "") then
    return nil, "model must be a non-empty string when set"
  end
  if config.session_policy ~= "reuse" and config.session_policy ~= "new" then
    return nil, "session_policy must be 'reuse' or 'new'"
  end
  if config.permission_presentation ~= "auto" and config.permission_presentation ~= "notify" then
    return nil, "permission_presentation must be 'auto' or 'notify'"
  end
  if type(config.idle_timeout) ~= "number" or config.idle_timeout < 0 then
    return nil, "idle_timeout must be a non-negative number"
  end
  if type(config.request_timeout) ~= "number" or config.request_timeout <= 0 then
    return nil, "request_timeout must be a positive number"
  end
  if type(config.input) ~= "table" then return nil, "input must be a table" end
  if type(config.input.width) ~= "number" or config.input.width < 1 or config.input.width % 1 ~= 0 then
    return nil, "input.width must be a positive integer"
  end
  if type(config.input.max_height) ~= "number" or config.input.max_height <= 0 then
    return nil, "input.max_height must be a positive number"
  end
  if type(config.ui) ~= "table" then return nil, "ui must be a table" end
  if config.ui.backend ~= "native" and config.ui.backend ~= "telescope" then
    return nil, "ui.backend must be 'native' or 'telescope'"
  end
  if type(config.ui.telescope) ~= "table" then return nil, "ui.telescope must be a table" end
  if type(config.mappings) ~= "table" then return nil, "mappings must be a table" end
  local known_mappings = { add_context = true, add_context_with_instruction = true, remove_context = true, open_context = true, open_sessions = true }
  for name, lhs in pairs(config.mappings) do
    if not known_mappings[name] then return nil, ("unknown mapping action %q"):format(name) end
    if lhs ~= false and (type(lhs) ~= "string" or lhs == "") then
      return nil, ("mappings.%s must be false or a non-empty string"):format(name)
    end
  end
  return config
end

M.defaults = defaults
return M

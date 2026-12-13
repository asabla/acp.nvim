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
    context = {
      width = 0.9,
      height = 0.85,
      list_width = 0.35,
      instruction_height = 0.28,
    },
    transcript = {
      position = "right",
      width = 0.45,
      height = 0.8,
    },
    sessions = {
      width = 0.9,
      height = 0.8,
    },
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
  local definition, err = harnesses.get(config.harness, config.command)
  if not definition then return nil, err end
  config.command = definition.command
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
  local function positive(path, value)
    if type(value) ~= "number" or value <= 0 then return nil, path .. " must be a positive number" end
    return true
  end
  for _, name in ipairs({ "context", "transcript", "sessions" }) do
    if type(config.ui[name]) ~= "table" then return nil, ("ui.%s must be a table"):format(name) end
    local ok, dimension_error = positive(("ui.%s.width"):format(name), config.ui[name].width)
    if not ok then return nil, dimension_error end
    ok, dimension_error = positive(("ui.%s.height"):format(name), config.ui[name].height)
    if not ok then return nil, dimension_error end
  end
  for _, dimension in ipairs({ "list_width", "instruction_height" }) do
    local value = config.ui.context[dimension]
    if type(value) ~= "number" or value <= 0 or value >= 1 then
      return nil, ("ui.context.%s must be between 0 and 1"):format(dimension)
    end
  end
  local positions = { float = true, left = true, right = true, top = true, bottom = true }
  if not positions[config.ui.transcript.position] then
    return nil, "ui.transcript.position must be 'float', 'left', 'right', 'top', or 'bottom'"
  end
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

local M = {}

M.protocol_version = 1

function M.client()
  -- Omitted capabilities are unsupported in ACP. Do not claim fs or terminal support.
  -- Lua cannot otherwise distinguish an empty JSON object from an empty array.
  return vim.empty_dict()
end

function M.supports(agent_capabilities, path)
  local value = agent_capabilities
  for part in path:gmatch("[^.]+") do
    if type(value) ~= "table" then return false end
    value = value[part]
  end
  return value ~= nil and value ~= false
end

return M

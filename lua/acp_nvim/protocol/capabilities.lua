local M = {}

M.protocol_version = 1

function M.client()
  -- Omitted capabilities are unsupported in ACP. Do not claim fs or terminal support.
  return {}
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

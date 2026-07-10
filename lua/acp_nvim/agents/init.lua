local M = {}

function M.get(config, name)
  local agent = config.agents[name]
  if not agent then return nil, ("unknown ACP agent %q; configure it in setup().agents"):format(name) end
  return { name = name, command = vim.deepcopy(agent.command) }
end

function M.names(config)
  local names = vim.tbl_keys(config.agents)
  table.sort(names)
  return names
end

return M

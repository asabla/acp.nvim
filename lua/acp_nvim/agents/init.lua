local M = {}

function M.get(config, name)
  local agent = config.agents[name]
  if not agent then return nil, ("unknown ACP agent %q; configure it in setup().agents"):format(name) end
  return { name = name, command = vim.deepcopy(agent.command), model = agent.model }
end

function M.models(config)
  local models = {}
  for name, agent in pairs(config.agents) do
    if agent.model then models[name] = agent.model end
  end
  return models
end

function M.names(config)
  local names = vim.tbl_keys(config.agents)
  table.sort(names)
  return names
end

return M

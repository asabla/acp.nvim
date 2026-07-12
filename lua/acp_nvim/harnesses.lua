local definitions = {
  opencode = { command = { "opencode", "acp" }, title = "OpenCode" },
  codex = { command = { "codex-acp" }, title = "Codex" },
  claudecode = { command = { "claude-agent-acp" }, title = "Claude Code" },
}

local M = {}

function M.get(name)
  local definition = definitions[name]
  if not definition then return nil, ("unknown harness %q"):format(tostring(name)) end
  local result = vim.deepcopy(definition)
  result.name = name
  return result
end

function M.names()
  local names = vim.tbl_keys(definitions)
  table.sort(names)
  return names
end

return M

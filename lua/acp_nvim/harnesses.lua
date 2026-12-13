local definitions = {
  opencode = { command = { "opencode", "acp" }, title = "OpenCode" },
  codex = { command = { "codex-acp" }, title = "Codex" },
}

local M = {}

function M.get(name, command)
  local definition = definitions[name]
  if not definition then return nil, ("unknown harness %q"):format(tostring(name)) end
  local result = vim.deepcopy(definition)
  if command ~= nil then
    if type(command) ~= "table" or not vim.islist(command) or #command == 0 then
      return nil, "command must be a non-empty list of strings"
    end
    for index, value in ipairs(command) do
      if type(value) ~= "string" or value:find("\0", 1, true) then
        return nil, ("command[%d] must be a string without NUL bytes"):format(index)
      end
    end
    if command[1]:match("^%s*$") then return nil, "command[1] must name an executable" end
    result.command = vim.deepcopy(command)
  end
  result.name = name
  return result
end

function M.names()
  local names = vim.tbl_keys(definitions)
  table.sort(names)
  return names
end

return M

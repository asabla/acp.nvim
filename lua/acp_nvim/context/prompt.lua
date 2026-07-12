local M = {}

function M.build(instruction, contexts, cwd)
  if type(instruction) ~= "string" or instruction:match("^%s*$") then return nil, "an overall instruction is required" end
  if not contexts or #contexts == 0 then return nil, "at least one staged context is required" end
  local lines = { instruction, "", "Project: " .. cwd, "", "Context:" }
  for _, context in ipairs(contexts) do
    lines[#lines + 1] = ("\n## %s:%d-%d"):format(context.path, context.start_line, context.end_line)
    if context.instruction and context.instruction ~= "" then lines[#lines + 1] = "Local instruction: " .. context.instruction end
    if #context.diagnostics > 0 then
      lines[#lines + 1] = "Diagnostics:"
      for _, diagnostic in ipairs(context.diagnostics) do lines[#lines + 1] = "- " .. diagnostic end
    end
    lines[#lines + 1] = "```"
    lines[#lines + 1] = context.text
    lines[#lines + 1] = "```"
  end
  lines[#lines + 1] = "\nRun appropriate tests and summarize changed files and validation."
  return table.concat(lines, "\n")
end

return M

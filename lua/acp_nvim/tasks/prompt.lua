local Anchor = require("acp_nvim.tasks.anchor")

local M = {}

local severity_names = {
  [vim.diagnostic.severity.ERROR] = "error",
  [vim.diagnostic.severity.WARN] = "warning",
  [vim.diagnostic.severity.INFO] = "info",
  [vim.diagnostic.severity.HINT] = "hint",
}

local function display_path(path, root)
  local normalized_root = vim.fs.normalize(root):gsub("/$", "")
  local normalized_path = vim.fs.normalize(path)
  if normalized_path:sub(1, #normalized_root + 1) == normalized_root .. "/" then
    return normalized_path:sub(#normalized_root + 2)
  end
  return normalized_path
end

local function context(anchor, range)
  if not range.bufnr then return anchor.context_before or {}, anchor.context_after or {} end
  local count = vim.api.nvim_buf_line_count(range.bufnr)
  local before = vim.api.nvim_buf_get_lines(range.bufnr, math.max(0, range.start_line - 2), range.start_line, false)
  local after = vim.api.nvim_buf_get_lines(range.bufnr, range.end_line + 1, math.min(count, range.end_line + 3), false)
  return before, after
end

local function diagnostics(range)
  if not range.bufnr then return {} end
  local found = {}
  for _, diagnostic in ipairs(vim.diagnostic.get(range.bufnr)) do
    local last = diagnostic.end_lnum or diagnostic.lnum
    if diagnostic.lnum <= range.end_line and last >= range.start_line then
      found[#found + 1] = ("- line %d [%s]: %s"):format(
        diagnostic.lnum + 1,
        severity_names[diagnostic.severity] or "unknown",
        diagnostic.message:gsub("\n", " ")
      )
    end
  end
  return found
end

function M.build(task, opts)
  opts = opts or {}
  local anchors = task.anchors or (task.anchor and { task.anchor }) or {}
  if #anchors == 0 then return nil, "task has no code context" end
  local has_primary = task.metadata and task.metadata.primary_context
  local context_instructions = task.metadata and task.metadata.context_instructions or {}
  local parts = {
    has_primary and "You are executing one code task with a primary target and supporting code contexts."
      or "You are executing one code task with a curated set of relevant code contexts.",
    "",
    "## Instruction",
    task.instruction,
  }
  local metadata = { contexts = {}, diagnostics = {}, buffer_changedticks = {} }
  for index, anchor in ipairs(anchors) do
    local range = Anchor.current(anchor)
    if not range.text or range.text == "" then return nil, ("context %d is empty"):format(index) end
    local before, after = context(anchor, range)
    local diagnostic_lines = diagnostics(range)
    local heading = has_primary and (index == 1 and "## Primary target" or ("## Supporting context %d"):format(index - 1))
      or ("## Context %d"):format(index)
    vim.list_extend(parts, {
      "", heading,
      "File: " .. display_path(anchor.path, task.project_root),
      ("Lines: %d-%d (1-based for display)"):format(range.start_line + 1, range.end_line + 1),
      "", "### Selected code", "```", range.text, "```",
    })
    local specific_instruction = context_instructions[index]
    if type(specific_instruction) == "string" and not specific_instruction:match("^%s*$") then
      vim.list_extend(parts, { "", "### Instruction for this context", specific_instruction })
    end
    if #before > 0 then vim.list_extend(parts, { "", "### Nearby code before", "```", table.concat(before, "\n"), "```" }) end
    if #after > 0 then vim.list_extend(parts, { "", "### Nearby code after", "```", table.concat(after, "\n"), "```" }) end
    vim.list_extend(parts, { "", "### Intersecting diagnostics" })
    if #diagnostic_lines > 0 then vim.list_extend(parts, diagnostic_lines) else parts[#parts + 1] = "None reported by Neovim." end
    metadata.contexts[#metadata.contexts + 1] = { anchor = anchor, range = range, diagnostics = diagnostic_lines }
    vim.list_extend(metadata.diagnostics, diagnostic_lines)
    if range.bufnr then metadata.buffer_changedticks[anchor.path] = vim.api.nvim_buf_get_changedtick(range.bufnr) end
  end
  local strict_scope = opts.scope ~= "related"
  local context_constraint
  if strict_scope and has_primary then
    context_constraint = "- Modify only the selected lines in the primary target. Supporting contexts are read-only unless they have their own explicit instruction."
  elseif strict_scope then
    context_constraint = "- Treat every selected range as a strict edit boundary. Modify only lines inside those ranges."
  elseif has_primary then
    context_constraint = "- Apply the instruction to the primary target; use supporting contexts only where relevant to complete it correctly."
  else
    context_constraint = "- Treat all selected contexts as parts of one task, not as separate instructions."
  end
  vim.list_extend(parts, {
    "",
    "## Constraints",
    context_constraint,
    "- Honor each context-specific instruction where one is present.",
    strict_scope and "- Do not edit surrounding lines, related helpers, or other files. If the task cannot be completed within the selected boundaries, stop and explain why."
      or "- Focus changes on these contexts and directly related helpers only.",
    "- Preserve unrelated user changes and do not overwrite unsaved editor buffers.",
    "- Run the relevant tests or checks for the change.",
    "- Finish by reporting changed files and tests run.",
  })
  if opts.extra_instructions ~= "" then
    vim.list_extend(parts, { "", "## Additional client instructions", opts.extra_instructions })
  end
  metadata.range = metadata.contexts[1].range
  metadata.buffer_changedtick = metadata.buffer_changedticks[anchors[1].path]
  local prompt = table.concat(parts, "\n")
  if opts.transform then
    local ok, transformed = pcall(opts.transform, prompt, task, metadata)
    if not ok then return nil, "prompt.transform failed: " .. tostring(transformed) end
    if type(transformed) ~= "string" or transformed:match("^%s*$") then
      return nil, "prompt.transform must return a non-empty string"
    end
    prompt = transformed
  end
  return prompt, metadata
end

return M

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

function M.build(task)
  if not task.anchor then return nil, "task has no code anchor" end
  local range = Anchor.current(task.anchor)
  if not range.text or range.text == "" then return nil, "anchored selection is empty" end
  local before, after = context(task.anchor, range)
  local diagnostic_lines = diagnostics(range)
  local parts = {
    "You are executing an anchored code task.",
    "",
    "## Instruction",
    task.instruction,
    "",
    "## Target",
    "File: " .. display_path(task.anchor.path, task.project_root),
    ("Lines: %d-%d (1-based for display)"):format(range.start_line + 1, range.end_line + 1),
    "",
    "## Selected code",
    "```",
    range.text,
    "```",
  }
  if #before > 0 then
    vim.list_extend(parts, { "", "## Context before", "```", table.concat(before, "\n"), "```" })
  end
  if #after > 0 then
    vim.list_extend(parts, { "", "## Context after", "```", table.concat(after, "\n"), "```" })
  end
  vim.list_extend(parts, { "", "## Diagnostics intersecting the selection" })
  if #diagnostic_lines > 0 then vim.list_extend(parts, diagnostic_lines) else parts[#parts + 1] = "None reported by Neovim." end
  vim.list_extend(parts, {
    "",
    "## Constraints",
    "- Focus changes on the selected code and directly related helpers only.",
    "- Preserve unrelated user changes and do not overwrite unsaved editor buffers.",
    "- Run the relevant tests or checks for the change.",
    "- Finish by reporting changed files and tests run.",
  })
  return table.concat(parts, "\n"), {
    range = range,
    diagnostics = diagnostic_lines,
    buffer_changedtick = range.bufnr and vim.api.nvim_buf_get_changedtick(range.bufnr) or nil,
  }
end

return M

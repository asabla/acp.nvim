local M = {}

---@class AcpAnchor
---@field path string Absolute normalized path.
---@field start_line integer 0-based start line.
---@field start_col integer 0-based start byte column.
---@field end_line integer 0-based end line.
---@field end_col integer 0-based, end-exclusive byte column.
---@field selected_text string
---@field selected_hash string
---@field context_before string[]
---@field context_after string[]
---@field extmark_id integer|nil
---@field buffer_changedtick integer|nil

M.namespace = vim.api.nvim_create_namespace("acp_nvim_tasks")
M.context_lines = 2
M.nearby_lines = 50

local function buffer_for_path(path)
  local bufnr = vim.fn.bufnr(path)
  if bufnr > 0 and vim.api.nvim_buf_is_loaded(bufnr) then return bufnr end
end

local function get_lines(path, bufnr)
  bufnr = bufnr or buffer_for_path(path)
  if bufnr then return vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), bufnr end
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok then return nil, nil, "cannot read anchor file " .. path end
  return lines, nil
end

local function position_at(text, offset)
  local before = text:sub(1, offset - 1)
  local _, newlines = before:gsub("\n", "")
  local last = before:match(".*\n()") or 1
  return newlines, #before - last + 1
end

local function range_for_match(text, start_offset, selected)
  local start_line, start_col = position_at(text, start_offset)
  local end_line, end_col = position_at(text, start_offset + #selected)
  return { start_line = start_line, start_col = start_col, end_line = end_line, end_col = end_col }
end

local function text_at(lines, range)
  if range.start_line < 0 or range.end_line >= #lines then return nil end
  if range.start_line == range.end_line then
    return (lines[range.start_line + 1] or ""):sub(range.start_col + 1, range.end_col)
  end
  local parts = { (lines[range.start_line + 1] or ""):sub(range.start_col + 1) }
  for line = range.start_line + 1, range.end_line - 1 do parts[#parts + 1] = lines[line + 1] or "" end
  parts[#parts + 1] = (lines[range.end_line + 1] or ""):sub(1, range.end_col)
  return table.concat(parts, "\n")
end

local function context_score(lines, range, anchor)
  local score = 0
  local before = anchor.context_before or {}
  local first = math.max(0, range.start_line - #before)
  local actual_before = {}
  for line = first, range.start_line - 1 do actual_before[#actual_before + 1] = lines[line + 1] end
  for i = 1, math.min(#before, #actual_before) do
    if before[#before - i + 1] == actual_before[#actual_before - i + 1] then score = score + 1 end
  end
  for i, expected in ipairs(anchor.context_after or {}) do
    if lines[range.end_line + 1 + i] == expected then score = score + 1 end
  end
  return score
end

local function find_matches(lines, selected)
  local text = table.concat(lines, "\n")
  local matches, offset = {}, 1
  while true do
    local start_offset = text:find(selected, offset, true)
    if not start_offset then break end
    matches[#matches + 1] = range_for_match(text, start_offset, selected)
    offset = start_offset + math.max(#selected, 1)
  end
  return matches
end

local function put_extmark(anchor, bufnr, label)
  if anchor.extmark_id then pcall(vim.api.nvim_buf_del_extmark, bufnr, M.namespace, anchor.extmark_id) end
  anchor.extmark_id = vim.api.nvim_buf_set_extmark(bufnr, M.namespace, anchor.start_line, anchor.start_col, {
    end_row = anchor.end_line,
    end_col = anchor.end_col,
    right_gravity = false,
    end_right_gravity = true,
    virt_text = { { label or " ACP task", "Comment" } },
    virt_text_pos = "eol",
  })
  anchor.buffer_changedtick = vim.api.nvim_buf_get_changedtick(bufnr)
end

function M.set_label(anchor, label)
  local current = M.current(anchor)
  if not current.bufnr or not anchor.extmark_id then return nil, "anchor is not attached to a loaded buffer" end
  anchor.start_line, anchor.start_col = current.start_line, current.start_col
  anchor.end_line, anchor.end_col = current.end_line, current.end_col
  put_extmark(anchor, current.bufnr, label)
  return true
end

--- Capture a 0-based, end-exclusive buffer range.
function M.capture(bufnr, start_line, start_col, end_line, end_col, opts)
  opts = opts or {}
  if not vim.api.nvim_buf_is_valid(bufnr) then return nil, "invalid buffer" end
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then return nil, "anchored tasks require a file-backed buffer" end
  path = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  local selected = table.concat(vim.api.nvim_buf_get_text(bufnr, start_line, start_col, end_line, end_col, {}), "\n")
  if selected == "" then return nil, "selected range is empty" end
  local all = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local before, after = {}, {}
  for line = math.max(0, start_line - M.context_lines), start_line - 1 do before[#before + 1] = all[line + 1] end
  for line = end_line + 1, math.min(#all - 1, end_line + M.context_lines) do after[#after + 1] = all[line + 1] end
  local anchor = {
    path = path,
    start_line = start_line,
    start_col = start_col,
    end_line = end_line,
    end_col = end_col,
    selected_text = selected,
    selected_hash = vim.fn.sha256(selected),
    context_before = before,
    context_after = after,
    extmark_id = nil,
    buffer_changedtick = vim.api.nvim_buf_get_changedtick(bufnr),
  }
  put_extmark(anchor, bufnr, opts.label)
  return anchor
end

function M.current(anchor, bufnr)
  bufnr = bufnr or buffer_for_path(anchor.path)
  if bufnr and anchor.extmark_id then
    local mark = vim.api.nvim_buf_get_extmark_by_id(bufnr, M.namespace, anchor.extmark_id, { details = true })
    if #mark > 0 then
      local details = mark[3]
      local range = { start_line = mark[1], start_col = mark[2], end_line = details.end_row, end_col = details.end_col }
      range.text = table.concat(vim.api.nvim_buf_get_text(bufnr, range.start_line, range.start_col, range.end_line, range.end_col, {}), "\n")
      range.bufnr = bufnr
      return range
    end
  end
  local range = { start_line = anchor.start_line, start_col = anchor.start_col, end_line = anchor.end_line, end_col = anchor.end_col, bufnr = bufnr }
  if bufnr then
    local ok, selected = pcall(vim.api.nvim_buf_get_text, bufnr, range.start_line, range.start_col, range.end_line, range.end_col, {})
    if ok then range.text = table.concat(selected, "\n") end
  end
  range.text = range.text or anchor.selected_text
  return range
end

function M.restore(anchor, opts)
  opts = opts or {}
  local lines, bufnr, err = get_lines(anchor.path, opts.bufnr)
  if not lines then return nil, err end
  local original = { start_line = anchor.start_line, start_col = anchor.start_col, end_line = anchor.end_line, end_col = anchor.end_col }
  local chosen
  if text_at(lines, original) == anchor.selected_text then
    chosen = original
  else
    local matches = find_matches(lines, anchor.selected_text)
    local nearby = {}
    for _, match in ipairs(matches) do
      if math.abs(match.start_line - anchor.start_line) <= (opts.nearby_lines or M.nearby_lines) then nearby[#nearby + 1] = match end
    end
    local candidates = #nearby > 0 and nearby or matches
    if #candidates == 1 then
      chosen = candidates[1]
    elseif #candidates > 1 then
      local best, best_score, tied = nil, -1, false
      for _, candidate in ipairs(candidates) do
        local score = context_score(lines, candidate, anchor)
        if score > best_score then best, best_score, tied = candidate, score, false
        elseif score == best_score then tied = true end
      end
      if not tied and best_score > 0 then chosen = best end
    end
  end
  if not chosen then return nil, "anchor text could not be located unambiguously" end
  anchor.start_line, anchor.start_col = chosen.start_line, chosen.start_col
  anchor.end_line, anchor.end_col = chosen.end_line, chosen.end_col
  if bufnr then put_extmark(anchor, bufnr, opts.label) else anchor.extmark_id = nil; anchor.buffer_changedtick = nil end
  return true, chosen
end

function M.detach(anchor)
  local bufnr = buffer_for_path(anchor.path)
  if bufnr and anchor.extmark_id then pcall(vim.api.nvim_buf_del_extmark, bufnr, M.namespace, anchor.extmark_id) end
  anchor.extmark_id = nil
end

function M.serializable(anchor)
  local copy = vim.deepcopy(anchor)
  local current = M.current(anchor)
  if current.bufnr and anchor.extmark_id then
    copy.start_line, copy.start_col = current.start_line, current.start_col
    copy.end_line, copy.end_col = current.end_line, current.end_col
    copy.selected_text = current.text
    copy.selected_hash = vim.fn.sha256(current.text)
  end
  copy.extmark_id = nil
  copy.buffer_changedtick = nil
  return copy
end

return M

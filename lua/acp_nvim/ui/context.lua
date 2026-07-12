local Highlights = require("acp_nvim.highlights")
local M = { name = "acp://context", marker = "--- context preview ---", instruction_start = 6 }

local function capture_draft(state, buf)
  if not vim.api.nvim_buf_is_valid(buf) then return end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  for index, line in ipairs(lines) do
    if line == M.marker then
      local draft = vim.list_slice(lines, M.instruction_start, index - 1)
      while draft[#draft] == "" do table.remove(draft) end
      state.instruction = table.concat(draft, "\n")
      return
    end
  end
end

function M.render(state, opts)
  local buf = state.context_buf
  if not buf or not vim.api.nvim_buf_is_valid(buf) then return end
  if not (opts and opts.skip_capture) then capture_draft(state, buf) end
  local lines = {
    "# ACP message",
    "# Write the overall instruction below. :write or s sends staged context.",
    "# Keys: e edit instruction · x stage/unstage · a stage all · u unstage all · d remove · J/K reorder · <CR> open · s send",
    "# [x] staged and included in the next send; [ ] unstaged and retained.",
    "# Overall instruction:",
  }
  if state.instruction and state.instruction ~= "" then vim.list_extend(lines, vim.split(state.instruction, "\n", { plain = true }))
  else lines[#lines + 1] = "" end
  lines[#lines + 1] = M.marker
  local line_ids, header_lines = {}, {}
  if #state.store:list() == 0 then lines[#lines + 1] = "(no context collected)" end
  for _, item in ipairs(state.store:list()) do
    local snapshot = assert(state.store:snapshot(item))
    local mark = item.staged and "[x]" or "[ ]"
    local note = item.instruction and (" — " .. item.instruction) or ""
    lines[#lines + 1] = ("%s %d  %s:%d-%d%s"):format(mark, item.id, vim.fn.fnamemodify(item.path, ":."), snapshot.start_line, snapshot.end_line, note)
    line_ids[#lines], header_lines[#lines] = item.id, true
    for _, source_line in ipairs(vim.split(snapshot.text, "\n", { plain = true })) do
      lines[#lines + 1] = "    " .. source_line; line_ids[#lines] = item.id
    end
  end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = true; vim.bo[buf].modified = false
  state.context_line_ids, state.context_header_lines = line_ids, header_lines
  Highlights.setup(); Highlights.clear(buf)
  Highlights.line(buf, 1, "AcpNvimTitle")
  Highlights.line(buf, 2, "AcpNvimHelp"); Highlights.line(buf, 3, "AcpNvimHelp"); Highlights.line(buf, 4, "AcpNvimHelp")
  Highlights.line(buf, 5, "AcpNvimMarker")
  for index, line in ipairs(lines) do
    if line == M.marker then Highlights.line(buf, index, "AcpNvimMarker")
    elseif header_lines[index] then
      local item = state.store:get(line_ids[index]); Highlights.line(buf, index, item.staged and "AcpNvimStaged" or "AcpNvimUnstaged")
    elseif line:sub(1, 4) == "    " then Highlights.line(buf, index, "AcpNvimCode") end
  end
end

local function current_id(state)
  return state.context_line_ids and state.context_line_ids[vim.api.nvim_win_get_cursor(0)[1]]
end

function M.open(state)
  local buf = state.context_buf
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    local existing = vim.fn.bufnr(M.name)
    if existing >= 0 then pcall(vim.api.nvim_buf_delete, existing, { force = true }) end
    buf = vim.api.nvim_create_buf(true, false); state.context_buf = buf
    vim.api.nvim_buf_set_name(buf, M.name)
    vim.bo[buf].buftype = "acwrite"; vim.bo[buf].bufhidden = "hide"; vim.bo[buf].swapfile = false; vim.bo[buf].filetype = "acp-context"
    local function map(lhs, callback, desc) vim.keymap.set("n", lhs, callback, { buffer = buf, silent = true, desc = desc }) end
    map("e", function() vim.api.nvim_win_set_cursor(0, { M.instruction_start, 0 }); vim.cmd.startinsert() end, "Edit overall instruction")
    map("x", function() capture_draft(state, buf); local id = current_id(state); if id then local item = state.store:get(id); state.store:stage(id, not item.staged); M.render(state) end end, "Stage context")
    map("a", function() capture_draft(state, buf); state.store:stage_all(true); M.render(state) end, "Stage all contexts")
    map("u", function() capture_draft(state, buf); state.store:stage_all(false); M.render(state) end, "Unstage all contexts")
    map("d", function() capture_draft(state, buf); local id = current_id(state); if id then state.store:remove(id); M.render(state) end end, "Remove context")
    map("J", function() local id = current_id(state); if id then state.store:move(id, 1); M.render(state) end end, "Move context down")
    map("K", function() local id = current_id(state); if id then state.store:move(id, -1); M.render(state) end end, "Move context up")
    map("<CR>", function() local item = state.store:get(current_id(state)); if item then vim.cmd.edit(vim.fn.fnameescape(item.path)); vim.api.nvim_win_set_cursor(0, { item.start_line, 0 }) end end, "Open context source")
    map("s", function() capture_draft(state, buf); state.send() end, "Send staged context")
    vim.api.nvim_create_autocmd("BufWriteCmd", { buffer = buf, callback = function() capture_draft(state, buf); state.send() end })
  end
  vim.api.nvim_set_current_buf(buf); M.render(state)
  return buf
end

return M

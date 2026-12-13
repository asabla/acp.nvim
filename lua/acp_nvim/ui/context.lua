local Highlights = require("acp_nvim.highlights")
local SnacksUI = require("acp_nvim.ui.snacks")

local M = {}

local names = {
  list = "acp://context/list",
  preview = "acp://context/preview",
  instruction = "acp://context/instruction",
}

local function valid(buf)
  return buf and vim.api.nvim_buf_is_valid(buf)
end

local function create_buffer(name, filetype, modifiable)
  local existing = vim.fn.bufnr(name)
  if existing >= 0 then pcall(vim.api.nvim_buf_delete, existing, { force = true }) end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, name)
  vim.bo[buf].buftype = modifiable and "acwrite" or "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = filetype
  vim.bo[buf].modifiable = modifiable
  return buf
end

local function capture_instruction(state)
  local buf = state.context_instruction_buf
  if not valid(buf) then return end
  state.instruction = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
end

local function set_lines(buf, lines, modifiable)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = modifiable
  vim.bo[buf].modified = false
end

local function selected_id(state)
  local buf = state.context_list_buf
  if not valid(buf) then return state.context_selected_id end
  local windows = vim.fn.win_findbuf(buf)
  if #windows > 0 then
    local line = vim.api.nvim_win_get_cursor(windows[1])[1]
    return state.context_line_ids and state.context_line_ids[line] or state.context_selected_id
  end
  return state.context_selected_id
end

local function preview_lines(state, item)
  if not item then
    return {
      "# No context selected",
      "",
      "Collect a source range, then return here to inspect it.",
    }
  end
  local snapshot, snapshot_error = state.store:snapshot(item)
  local lines = {}
  if item.instruction and item.instruction ~= "" then
    lines[#lines + 1] = "# Local instruction"
    vim.list_extend(lines, vim.split(item.instruction, "\n", { plain = true }))
    lines[#lines + 1] = ""
  end
  if not snapshot then
    lines[#lines + 1] = "# Stale context"
    lines[#lines + 1] = snapshot_error
    return lines
  end
  lines[#lines + 1] = ("# %s:%d-%d"):format(item.path, snapshot.start_line, snapshot.end_line)
  lines[#lines + 1] = ""
  vim.list_extend(lines, vim.split(snapshot.text, "\n", { plain = true }))
  return lines
end

function M.render_preview(state, id)
  local buf = state.context_preview_buf
  if not valid(buf) then return end
  id = id or selected_id(state)
  local item = id and state.store:get(id) or state.store:list()[1]
  state.context_selected_id = item and item.id or nil
  local lines = preview_lines(state, item)
  set_lines(buf, lines, false)
  vim.bo[buf].filetype = item and vim.filetype.match({ filename = item.path }) or "acp-context-preview"
  Highlights.setup()
  Highlights.clear(buf)
  for index, line in ipairs(lines) do
    if line:match("^# ") then Highlights.line(buf, index, "AcpNvimTitle") end
  end
end

function M.render(state, opts)
  local list_buf, instruction_buf = state.context_list_buf, state.context_instruction_buf
  if not valid(list_buf) or not valid(instruction_buf) then return end
  if not (opts and opts.skip_capture) then capture_instruction(state) end

  local lines = {
    "# Collected context",
    "# x toggle · a/u all/none · d remove · J/K reorder",
    "# e instruction · <CR> source · s send · S choose session · q close",
    "",
  }
  local line_ids = {}
  local items = state.store:list()
  if #items == 0 then lines[#lines + 1] = "(no context collected)" end
  for _, item in ipairs(items) do
    local snapshot = state.store:snapshot(item)
    local location = snapshot
        and ("%s:%d-%d"):format(vim.fn.fnamemodify(item.path, ":."), snapshot.start_line, snapshot.end_line)
      or (vim.fn.fnamemodify(item.path, ":.") .. " (stale)")
    local note = item.instruction and item.instruction:gsub("%s+", " ") or ""
    lines[#lines + 1] = ("%s %-4d %s%s"):format(item.staged and "[x]" or "[ ]", item.id, location, note ~= "" and (" — " .. note) or "")
    line_ids[#lines] = item.id
  end
  state.context_line_ids = line_ids
  set_lines(list_buf, lines, false)

  local instruction = vim.split(state.instruction or "", "\n", { plain = true })
  if #instruction == 0 then instruction = { "" } end
  set_lines(instruction_buf, instruction, true)

  Highlights.setup()
  Highlights.clear(list_buf)
  Highlights.line(list_buf, 1, "AcpNvimTitle")
  Highlights.line(list_buf, 2, "AcpNvimHelp")
  Highlights.line(list_buf, 3, "AcpNvimHelp")
  for line, id in pairs(line_ids) do
    local item = state.store:get(id)
    Highlights.line(list_buf, line, item and item.staged and "AcpNvimStaged" or "AcpNvimUnstaged")
  end
  M.render_preview(state)
end

local function close(state)
  if state.context_layout and not state.context_layout.closed then state.context_layout:close() end
end

local function focus_instruction(state)
  capture_instruction(state)
  local view = state.context_windows and state.context_windows.instruction
  if view then
    view:focus()
    vim.cmd.startinsert()
  end
end

local function open_source(state)
  capture_instruction(state)
  local item = state.store:get(selected_id(state))
  if not item then return end
  local snapshot, err = state.store:snapshot(item)
  if not snapshot then return vim.notify("acp.nvim: " .. err, vim.log.levels.WARN) end
  close(state)
  vim.cmd.edit(vim.fn.fnameescape(item.path))
  vim.api.nvim_win_set_cursor(0, { snapshot.start_line, 0 })
end

local function map(buf, mode, lhs, callback, desc)
  vim.keymap.set(mode, lhs, callback, { buffer = buf, silent = true, desc = desc })
end

local function ensure_buffers(state)
  if valid(state.context_list_buf) and valid(state.context_preview_buf) and valid(state.context_instruction_buf) then return end
  local legacy = vim.fn.bufnr("acp://context")
  if legacy >= 0 then pcall(vim.api.nvim_buf_delete, legacy, { force = true }) end
  local list_buf = create_buffer(names.list, "acp-context", false)
  local preview_buf = create_buffer(names.preview, "acp-context-preview", false)
  local instruction_buf = create_buffer(names.instruction, "acp-instruction", true)
  state.context_list_buf, state.context_preview_buf, state.context_instruction_buf = list_buf, preview_buf, instruction_buf

  map(list_buf, "n", "x", function()
    local id = selected_id(state)
    if id then local item = state.store:get(id); state.store:stage(id, not item.staged); M.render(state, { skip_capture = true }) end
  end, "Stage context")
  map(list_buf, "n", "a", function() state.store:stage_all(true); M.render(state, { skip_capture = true }) end, "Stage all contexts")
  map(list_buf, "n", "u", function() state.store:stage_all(false); M.render(state, { skip_capture = true }) end, "Unstage all contexts")
  map(list_buf, "n", "d", function()
    local id = selected_id(state)
    if id then state.store:remove(id); M.render(state, { skip_capture = true }) end
  end, "Remove context")
  map(list_buf, "n", "J", function()
    local id = selected_id(state)
    if id then state.store:move(id, 1); M.render(state, { skip_capture = true }) end
  end, "Move context down")
  map(list_buf, "n", "K", function()
    local id = selected_id(state)
    if id then state.store:move(id, -1); M.render(state, { skip_capture = true }) end
  end, "Move context up")
  map(list_buf, "n", "e", function() focus_instruction(state) end, "Edit overall instruction")
  map(list_buf, "n", "<CR>", function() open_source(state) end, "Open context source")
  map(list_buf, "n", "s", function() capture_instruction(state); state.send() end, "Send staged context")
  map(list_buf, "n", "S", function() capture_instruction(state); state.send_to_session() end, "Send staged context to session")
  map(list_buf, "n", "q", function() close(state) end, "Close context")
  map(preview_buf, "n", "q", function() close(state) end, "Close context")
  map(instruction_buf, { "n", "i" }, "<C-s>", function() capture_instruction(state); state.send() end, "Send staged context")
  map(instruction_buf, "n", "s", function() capture_instruction(state); state.send() end, "Send staged context")
  map(instruction_buf, "n", "S", function() capture_instruction(state); state.send_to_session() end, "Send staged context to session")
  map(instruction_buf, "n", "q", function() capture_instruction(state); close(state) end, "Close context")

  vim.api.nvim_create_autocmd("CursorMoved", {
    buffer = list_buf,
    callback = function() M.render_preview(state, selected_id(state)) end,
  })
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "BufLeave" }, {
    buffer = instruction_buf,
    callback = function() capture_instruction(state) end,
  })
  vim.api.nvim_create_autocmd("BufWriteCmd", {
    buffer = instruction_buf,
    callback = function() capture_instruction(state); state.send() end,
  })
end

function M.open(state)
  local snacks, dependency_error = SnacksUI.get()
  if not snacks then return nil, dependency_error end
  ensure_buffers(state)
  M.render(state, { skip_capture = true })
  if state.context_layout and not state.context_layout.closed then
    state.context_windows.list:focus()
    return state.context_list_buf
  end

  local list = snacks.win({ buf = state.context_list_buf, show = false, enter = false, fixbuf = true, minimal = true })
  local preview = snacks.win({ buf = state.context_preview_buf, show = false, enter = false, fixbuf = true, minimal = true, wo = { wrap = false } })
  local instruction = snacks.win({
    buf = state.context_instruction_buf,
    show = false,
    enter = false,
    fixbuf = true,
    minimal = true,
    wo = { wrap = true, linebreak = true, breakindent = true },
  })
  local ui = state.config.ui.context
  local layout
  layout = snacks.layout.new({
    wins = { list = list, preview = preview, instruction = instruction },
    layout = {
      box = "vertical",
      width = ui.width,
      height = ui.height,
      border = "rounded",
      title = " ACP context ",
      title_pos = "center",
      {
        box = "horizontal",
        height = 1 - ui.instruction_height,
        { win = "list", width = ui.list_width, title = " Contexts ", border = "right" },
        { win = "preview", title = " Source " },
      },
      { win = "instruction", height = ui.instruction_height, title = " Overall instruction ", border = "top" },
    },
    on_close = function()
      if state.context_layout == layout then
        capture_instruction(state)
        state.context_layout, state.context_windows = nil, nil
      end
    end,
  })
  state.context_layout = layout
  state.context_windows = { list = list, preview = preview, instruction = instruction }
  layout:show()
  list:focus()
  return state.context_list_buf
end

return M

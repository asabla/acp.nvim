local Anchor = require("acp_nvim.tasks.anchor")
local Highlights = require("acp_nvim.ui.highlights")

local M = {
  buffer = nil, window = nil, controller = nil, actions = nil, line_to_id = {}, subscriptions = {},
  namespace = vim.api.nvim_create_namespace("acp_nvim_context_ui"),
}

local function display_text(value)
  if value == nil then return "" end
  if type(value) == "string" then return value end
  return vim.inspect(value)
end

local function short(text, width)
  text = display_text(text):gsub("%s+", " ")
  return #text > width and text:sub(1, width - 1) .. "…" or text
end

local function display_path(path, root)
  local normalized_path = vim.fs.normalize(path)
  local normalized_root = vim.fs.normalize(root):gsub("/$", "")
  if normalized_path:sub(1, #normalized_root + 1) == normalized_root .. "/" then
    return normalized_path:sub(#normalized_root + 2)
  end
  return normalized_path
end

local function code_preview(text, start_line)
  local source = vim.split(display_text(text), "\n", { plain = true })
  local shown = {}
  if #source <= 20 then
    for index, line in ipairs(source) do shown[#shown + 1] = { number = start_line + index, text = line } end
  else
    for index = 1, 10 do shown[#shown + 1] = { number = start_line + index, text = source[index] } end
    shown[#shown + 1] = { omitted = #source - 20 }
    for index = #source - 9, #source do shown[#shown + 1] = { number = start_line + index, text = source[index] } end
  end
  return shown, #tostring(start_line + #source)
end

local function selected_id()
  if not M.buffer or vim.api.nvim_get_current_buf() ~= M.buffer then return nil end
  local line = vim.api.nvim_win_get_cursor(0)[1]
  while line > 0 do if M.line_to_id[line] then return M.line_to_id[line] end; line = line - 1 end
end

local function invoke(name, ...)
  local action = M.actions and M.actions[name]
  if action then action(selected_id(), ...) end
end

function M.render()
  if not M.buffer or not vim.api.nvim_buf_is_valid(M.buffer) or not M.controller then return end
  local queue, contexts = M.controller.queue, M.controller.contexts
  local active = queue.active_task_id and queue:get(queue.active_task_id) or nil
  local tasks = queue:list()
  local latest = tasks[#tasks]
  local visible_task = active or (latest and latest.status ~= "completed" and latest)
  local lines = {
    "ACP Harness Context",
    ("selected: %d · harness: %s"):format(#contexts, visible_task and visible_task.status or "idle"),
    "",
    "s run one shared instruction with all contexts · c cancel run · d remove · K/J reorder · <CR> jump · R re-anchor · C clear · t transcript",
    "",
  }
  M.line_to_id = {}
  for index, entry in ipairs(contexts) do
    local anchor = entry.anchor
    local current = Anchor.current(anchor)
    M.line_to_id[#lines + 1] = entry.id
    lines[#lines + 1] = ("%d. [%s] %s:%d-%d"):format(
      index,
      entry.status,
      display_path(anchor.path, M.controller.root),
      current.start_line + 1,
      current.end_line + 1
    )
    lines[#lines + 1] = "    ┌─ selected code"
    local preview, number_width = code_preview(current.text or anchor.selected_text, current.start_line)
    for _, code_line in ipairs(preview) do
      if code_line.omitted then
        lines[#lines + 1] = ("    %s │ … %d lines omitted …"):format(string.rep(" ", number_width), code_line.omitted)
      else
        lines[#lines + 1] = ("    %" .. number_width .. "d │ %s"):format(code_line.number, code_line.text)
      end
    end
    lines[#lines + 1] = "    └─"
    if type(entry.instruction) == "string" and not entry.instruction:match("^%s*$") then
      lines[#lines + 1] = "    instruction:"
      for _, instruction_line in ipairs(vim.split(entry.instruction, "\n", { plain = true })) do
        lines[#lines + 1] = "      " .. instruction_line
      end
    end
    if entry.error then lines[#lines + 1] = "    error: " .. short(entry.error, 100) end
    if entry.legacy_instruction then lines[#lines + 1] = "    migrated from legacy task: " .. short(entry.legacy_instruction, 80) end
    lines[#lines + 1] = ""
  end
  if #contexts == 0 then lines[#lines + 1] = "No context selected. Use :AcpAct for an instructed range or :AcpContext to collect shared context." end
  if visible_task then
    lines[#lines + 1] = ""
    lines[#lines + 1] = ("%s: [%s] %s · agent: %s · model: %s · session: %s"):format(
      active and "Active run" or "Last run",
      visible_task.status,
      short(visible_task.instruction, 80),
      visible_task.provider,
      visible_task.model or "default",
      visible_task.session_id or (active and "starting" or "not started")
    )
    if visible_task.last_error then lines[#lines + 1] = "    error: " .. short(visible_task.last_error, 140) end
  end
  vim.bo[M.buffer].modifiable = true
  vim.api.nvim_buf_set_lines(M.buffer, 0, -1, false, lines)
  vim.bo[M.buffer].modifiable = false
  Highlights.setup()
  vim.api.nvim_buf_clear_namespace(M.buffer, M.namespace, 0, -1)
  for index, line in ipairs(lines) do
    local row = index - 1
    if index == 1 then Highlights.line(M.buffer, M.namespace, row, "AcpTitle")
    elseif index == 2 then Highlights.line(M.buffer, M.namespace, row, "AcpMetadata")
    elseif index == 4 then Highlights.line(M.buffer, M.namespace, row, "AcpHelp")
    elseif line:match("^%d+%. %[ready%]") then Highlights.line(M.buffer, M.namespace, row, "AcpReady")
    elseif line:match("^%d+%. %[stale%]") then Highlights.line(M.buffer, M.namespace, row, "AcpError")
    elseif line:find("┌", 1, true) or line:find("└", 1, true) or line:match("lines omitted") then
      Highlights.line(M.buffer, M.namespace, row, "AcpMetadata")
    elseif line:match("^    %s*%d+ │") then
      local pipe = line:find("│", 1, true)
      Highlights.line(M.buffer, M.namespace, row, "AcpLineNumber", 0, pipe and pipe - 1 or -1)
    elseif line:match("^    instruction:") then Highlights.line(M.buffer, M.namespace, row, "AcpSection")
    elseif line:match("^      ") then Highlights.line(M.buffer, M.namespace, row, "AcpInstruction")
    elseif line:match("^    error:") then Highlights.line(M.buffer, M.namespace, row, "AcpError")
    elseif line:match("^Active run:") then Highlights.line(M.buffer, M.namespace, row, "AcpPending")
    elseif line:match("^Last run: %[failed%]") or line:match("^Last run: %[stale%]") then
      Highlights.line(M.buffer, M.namespace, row, "AcpError")
    elseif line:match("^Last run:") then Highlights.line(M.buffer, M.namespace, row, "AcpPending") end
  end
end

local function configure_buffer(buf)
  vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].swapfile = "nofile", "hide", false
  vim.bo[buf].filetype = "acp-context"
  local maps = {
    { "s", function() invoke("start") end, "Run harness with selected contexts" },
    { "c", function() invoke("cancel") end, "Cancel active harness run" },
    { "d", function() invoke("delete") end, "Remove selected context" },
    { "K", function() invoke("move", -1) end, "Move context up" },
    { "J", function() invoke("move", 1) end, "Move context down" },
    { "<CR>", function() invoke("jump") end, "Jump to selected context" },
    { "R", function() invoke("reanchor") end, "Re-anchor selected context" },
    { "C", function() invoke("clear") end, "Clear context set" },
    { "t", function() invoke("transcript") end, "Open transcript" },
    { "q", function() if M.window and vim.api.nvim_win_is_valid(M.window) then vim.api.nvim_win_close(M.window, true) end end, "Close context view" },
  }
  for _, map in ipairs(maps) do vim.keymap.set("n", map[1], map[2], { buffer = buf, desc = map[3], silent = true }) end
end

local function existing_context_buffer()
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_get_name(bufnr) == "acp://context" then
      return bufnr
    end
  end
end

function M.open(controller, actions)
  M.controller, M.actions = controller, actions
  if not M.buffer or not vim.api.nvim_buf_is_valid(M.buffer) then
    M.buffer = existing_context_buffer()
    if not M.buffer then
      M.buffer = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_buf_set_name(M.buffer, "acp://context")
    elseif not vim.api.nvim_buf_is_loaded(M.buffer) then
      vim.fn.bufload(M.buffer)
    end
  end
  configure_buffer(M.buffer)
  if not M.subscriptions[controller] then
    M.subscriptions[controller] = true
    controller:subscribe(function() if M.controller == controller then vim.schedule(M.render) end end)
  end
  local windows = vim.fn.win_findbuf(M.buffer)
  if #windows > 0 then M.window = windows[1]; vim.api.nvim_set_current_win(M.window)
  else vim.cmd("botright new"); M.window = vim.api.nvim_get_current_win(); vim.api.nvim_win_set_buf(M.window, M.buffer) end
  M.render()
  return M.buffer
end

return M

local M = { buffer = nil, window = nil, controller = nil, actions = nil, line_to_id = {}, subscriptions = {} }

local function short(text, width)
  text = (text or ""):gsub("%s+", " ")
  return #text > width and text:sub(1, width - 1) .. "…" or text
end

local function selected_id()
  if not M.buffer or vim.api.nvim_get_current_buf() ~= M.buffer then return nil end
  local line = vim.api.nvim_win_get_cursor(0)[1]
  while line > 0 do
    if M.line_to_id[line] then return M.line_to_id[line] end
    line = line - 1
  end
end

local function invoke(name, ...)
  local action = M.actions and M.actions[name]
  if action then action(selected_id(), ...) end
end

function M.render()
  if not M.buffer or not vim.api.nvim_buf_is_valid(M.buffer) or not M.controller then return end
  local queue = M.controller.queue
  local lines = {
    "ACP Task Queue",
    ("state: %s%s"):format(queue.state, queue.pause_reason and " · " .. queue.pause_reason or ""),
    "",
  }
  M.line_to_id = {}
  for index, task in ipairs(queue:list()) do
    local anchor = task.anchor or {}
    local dependency_parts = {}
    for _, id in ipairs(task.dependencies or {}) do
      local dependency = queue:get(id)
      dependency_parts[#dependency_parts + 1] = id .. ":" .. (dependency and dependency.status or "missing")
    end
    local dependency_state = #dependency_parts == 0 and "none" or table.concat(dependency_parts, ", ")
    local first = #lines + 1
    M.line_to_id[first] = task.id
    lines[#lines + 1] = ("%s %d. [%s] %s"):format(task.id == queue.active_task_id and ">" or " ", index, task.status, short(task.instruction, 68))
    lines[#lines + 1] = ("    target: %s:%d-%d"):format(anchor.path or "none", (anchor.start_line or -1) + 1, (anchor.end_line or -1) + 1)
    lines[#lines + 1] = ("    agent: %s · session: %s · created: %s"):format(task.provider, task.session_id or "new", task.created_at)
    lines[#lines + 1] = ("    attempts: %d · dependencies: %s"):format(#(task.attempts or {}), dependency_state)
    if task.last_error then lines[#lines + 1] = "    error: " .. short(task.last_error, 100) end
    lines[#lines + 1] = ""
  end
  if #queue.order == 0 then lines[#lines + 1] = "No tasks." end
  vim.bo[M.buffer].modifiable = true
  vim.api.nvim_buf_set_lines(M.buffer, 0, -1, false, lines)
  vim.bo[M.buffer].modifiable = false
end

local function configure_buffer(buf)
  vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].swapfile = "nofile", "hide", false
  vim.bo[buf].filetype = "acp-queue"
  local maps = {
    { "s", function() invoke("start") end, "Start or resume queue" },
    { "p", function() invoke("pause") end, "Pause queue" },
    { "c", function() invoke("cancel") end, "Cancel active task" },
    { "r", function() invoke("retry") end, "Retry selected task" },
    { "d", function() invoke("delete") end, "Delete selected task" },
    { "K", function() invoke("move", -1) end, "Move task up" },
    { "J", function() invoke("move", 1) end, "Move task down" },
    { "<CR>", function() invoke("jump") end, "Jump to task anchor" },
    { "e", function() invoke("edit") end, "Edit task instruction" },
    { "gA", function() invoke("agent") end, "Change task agent" },
    { "R", function() invoke("reanchor") end, "Re-anchor stale task from visual selection" },
    { "x", function() invoke("approve") end, "Mark task reviewed" },
    { "t", function() invoke("transcript") end, "Open transcript" },
    { "q", function() if M.window and vim.api.nvim_win_is_valid(M.window) then vim.api.nvim_win_close(M.window, true) end end, "Close queue" },
  }
  for _, map in ipairs(maps) do vim.keymap.set("n", map[1], map[2], { buffer = buf, desc = map[3], silent = true }) end
end

function M.open(controller, actions)
  M.controller, M.actions = controller, actions
  if not M.buffer or not vim.api.nvim_buf_is_valid(M.buffer) then
    M.buffer = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(M.buffer, "acp://queue")
    configure_buffer(M.buffer)
  end
  if not M.subscriptions[controller] then
    M.subscriptions[controller] = true
    controller:subscribe(function() if M.controller == controller then vim.schedule(M.render) end end)
  end
  local windows = vim.fn.win_findbuf(M.buffer)
  if #windows > 0 then M.window = windows[1]; vim.api.nvim_set_current_win(M.window)
  else
    vim.cmd("botright new")
    M.window = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(M.window, M.buffer)
  end
  M.render()
  return M.buffer
end

return M

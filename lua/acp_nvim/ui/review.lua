local Highlights = require("acp_nvim.ui.highlights")

local M = {
  buffer = nil, window = nil, manager = nil, tasks = {}, line_to_task = {}, file_index = {},
  namespace = vim.api.nvim_create_namespace("acp_nvim_review_ui"),
}

local function short(text, width)
  text = (text or ""):gsub("%s+", " ")
  return #text > width and text:sub(1, width - 1) .. "…" or text
end

local function selected_task()
  if not M.buffer or vim.api.nvim_get_current_buf() ~= M.buffer then return M.tasks[#M.tasks] end
  local line = vim.api.nvim_win_get_cursor(0)[1]
  while line > 0 do if M.line_to_task[line] then return M.line_to_task[line] end; line = line - 1 end
end

local function changed_files(task)
  return task and task.result and task.result.change_record and task.result.change_record.files or {}
end

local function selected_file(task, delta)
  local files = changed_files(task); if #files == 0 then return nil end
  local index = M.file_index[task.id] or 1
  index = ((index - 1 + (delta or 0)) % #files) + 1
  M.file_index[task.id] = index
  return files[index].path
end

local function open_file(task, delta)
  local path = selected_file(task, delta); if not path then return end
  local absolute = task.result.change_record.root .. "/" .. path
  if vim.uv.fs_stat(absolute) then vim.cmd.edit(vim.fn.fnameescape(absolute))
  else vim.notify("acp.nvim: changed file was deleted: " .. path, vim.log.levels.WARN) end
end

local function git_show(root, ref, path, callback)
  vim.system({ "git", "-C", root, "show", ref .. ":" .. path }, { text = true }, function(result)
    vim.schedule(function() callback(result.code == 0 and result.stdout or "") end)
  end)
end

local function open_diff(task)
  local record = task.result.change_record
  local path = selected_file(task); if not path then return end
  if record.kind ~= "git" or not record.baseline_ref then open_file(task); return end
  git_show(record.root, record.baseline_ref, path, function(before)
    local current = record.root .. "/" .. path
    if vim.uv.fs_stat(current) then vim.cmd.edit(vim.fn.fnameescape(current)) else vim.cmd("enew") end
    vim.cmd("diffthis")
    vim.cmd("leftabove vsplit")
    local baseline = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(baseline, "acp://review/baseline/" .. task.id .. "/" .. path)
    vim.bo[baseline].buftype, vim.bo[baseline].bufhidden, vim.bo[baseline].swapfile = "nofile", "wipe", false
    vim.api.nvim_buf_set_lines(baseline, 0, -1, false, vim.split(before, "\n", { plain = true }))
    vim.bo[baseline].modifiable = false
    vim.api.nvim_win_set_buf(0, baseline)
    vim.cmd("diffthis")
  end)
end

function M.render()
  if not M.buffer or not vim.api.nvim_buf_is_valid(M.buffer) then return end
  local lines = { "ACP Change Review", "", "a accept · n needs changes · r safe revert · o open · d diff · ]f/[f files · ]h/[h hunks · t transcript · R retry", "" }
  M.line_to_task = {}
  for _, task in ipairs(M.tasks) do
    local record, reported = task.result.change_record, task.result.reported or {}
    M.line_to_task[#lines + 1] = task
    lines[#lines + 1] = ("[%s] %s"):format(task.status, short(task.instruction, 90))
    lines[#lines + 1] = ("  task: %s · agent: %s · model: %s · session: %s · attempt: %d"):format(
      task.id, task.provider, task.model or "default", task.session_id or "none", #(task.attempts or {})
    )
    lines[#lines + 1] = ("  baseline: %s · review: %s"):format(record.head or "filesystem", task.review and task.review.decision or "pending")
    if reported.summary then lines[#lines + 1] = "  agent summary: " .. short(reported.summary, 120) end
    if #(reported.tests or {}) > 0 then lines[#lines + 1] = "  tests: " .. short(table.concat(reported.tests, "; "), 120) end
    for _, warning in ipairs(reported.warnings or {}) do lines[#lines + 1] = "  warning: " .. short(warning, 120) end
    for _, conflict in ipairs(record.buffer_conflicts or {}) do lines[#lines + 1] = "  conflict: buffer diverged: " .. conflict end
    for _, conflict in ipairs(record.overlap or {}) do lines[#lines + 1] = "  warning: task overlaps pre-existing changes: " .. conflict end
    local discrepancies = task.result.discrepancies or {}
    for _, path in ipairs(discrepancies.reported_not_detected or {}) do lines[#lines + 1] = "  discrepancy: reported but not detected: " .. path end
    for _, path in ipairs(discrepancies.detected_not_reported or {}) do lines[#lines + 1] = "  discrepancy: detected but not reported: " .. path end
    lines[#lines + 1] = "  files:"
    for _, item in ipairs(record.files or {}) do lines[#lines + 1] = ("    %s %s"):format(item.status, item.path) end
    if #(record.files or {}) == 0 then lines[#lines + 1] = "    (no repository changes detected)" end
    lines[#lines + 1] = ""
  end
  if #M.tasks == 0 then lines[#lines + 1] = "No task change records are available." end
  vim.bo[M.buffer].modifiable = true; vim.api.nvim_buf_set_lines(M.buffer, 0, -1, false, lines); vim.bo[M.buffer].modifiable = false
  Highlights.setup()
  vim.api.nvim_buf_clear_namespace(M.buffer, M.namespace, 0, -1)
  for index, line in ipairs(lines) do
    local row = index - 1
    if index == 1 then Highlights.line(M.buffer, M.namespace, row, "AcpTitle")
    elseif index == 3 then Highlights.line(M.buffer, M.namespace, row, "AcpHelp")
    elseif line:match("^%[needs_review%]") then Highlights.line(M.buffer, M.namespace, row, "AcpPending")
    elseif line:match("^%[completed%]") then Highlights.line(M.buffer, M.namespace, row, "AcpReady")
    elseif line:match("^%[failed%]") or line:match("^%[stale%]") then Highlights.line(M.buffer, M.namespace, row, "AcpError")
    elseif line:match("^  task:") or line:match("^  baseline:") then Highlights.line(M.buffer, M.namespace, row, "AcpMetadata")
    elseif line:match("^  agent summary:") or line:match("^  tests:") then Highlights.line(M.buffer, M.namespace, row, "AcpInstruction")
    elseif line:match("^  warning:") or line:match("^  discrepancy:") then Highlights.line(M.buffer, M.namespace, row, "AcpPending")
    elseif line:match("^  conflict:") then Highlights.line(M.buffer, M.namespace, row, "AcpError")
    elseif line:match("^  files:") then Highlights.line(M.buffer, M.namespace, row, "AcpSection")
    elseif line:match("^    A ") then Highlights.line(M.buffer, M.namespace, row, "AcpAdded")
    elseif line:match("^    M ") then Highlights.line(M.buffer, M.namespace, row, "AcpChanged")
    elseif line:match("^    D ") then Highlights.line(M.buffer, M.namespace, row, "AcpDeleted") end
  end
end

local function existing_review_buffer()
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_get_name(bufnr) == "acp://review" then return bufnr end
  end
end

local function action(name, ...)
  local task = selected_task(); if task and M.actions and M.actions[name] then M.actions[name](task, ...) end
end

local function configure(buf)
  vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].swapfile, vim.bo[buf].filetype = "nofile", "hide", false, "acp-review"
  local maps = {
    { "a", function() action("accept") end, "Accept task" }, { "n", function() action("needs_changes") end, "Request changes" },
    { "r", function() action("revert") end, "Safely revert task" }, { "o", function() open_file(selected_task()) end, "Open changed file" },
    { "d", function() open_diff(selected_task()) end, "Open task diff" }, { "]f", function() open_file(selected_task(), 1) end, "Next changed file" },
    { "[f", function() open_file(selected_task(), -1) end, "Previous changed file" }, { "]h", function() pcall(vim.cmd, "normal ]c") end, "Next diff hunk" },
    { "[h", function() pcall(vim.cmd, "normal [c") end, "Previous diff hunk" }, { "t", function() action("transcript") end, "Open transcript" },
    { "R", function() action("retry") end, "Rerun task" }, { "f", function() action("followup") end, "Create follow-up task" },
    { "q", function() if M.window and vim.api.nvim_win_is_valid(M.window) then vim.api.nvim_win_close(M.window, true) end end, "Close review" },
  }
  for _, map in ipairs(maps) do vim.keymap.set("n", map[1], map[2], { buffer = buf, desc = map[3], silent = true }) end
end

function M.open(manager, tasks, actions)
  M.manager, M.tasks, M.actions = manager, tasks or {}, actions or {}
  if not M.buffer or not vim.api.nvim_buf_is_valid(M.buffer) then
    M.buffer = existing_review_buffer()
    if not M.buffer then M.buffer = vim.api.nvim_create_buf(false, true); vim.api.nvim_buf_set_name(M.buffer, "acp://review")
    elseif not vim.api.nvim_buf_is_loaded(M.buffer) then vim.fn.bufload(M.buffer) end
  end
  configure(M.buffer)
  local windows = vim.fn.win_findbuf(M.buffer)
  if #windows > 0 then M.window = windows[1]; vim.api.nvim_set_current_win(M.window)
  else vim.cmd("botright new"); M.window = vim.api.nvim_get_current_win(); vim.api.nvim_win_set_buf(M.window, M.buffer) end
  M.render(); return M.buffer
end

return M

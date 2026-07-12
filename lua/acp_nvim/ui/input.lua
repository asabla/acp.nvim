local M = { active = nil }

local function model_option(value)
  if type(value) == "string" then return { value = value, name = value } end
  return value
end

local function close_active(active, cancelled)
  if not active then return end
  if M.active == active then M.active = nil end
  if active.win and vim.api.nvim_win_is_valid(active.win) then vim.api.nvim_win_close(active.win, true) end
  if active.buf and vim.api.nvim_buf_is_valid(active.buf) then vim.api.nvim_buf_delete(active.buf, { force = true }) end
  if cancelled and active.opts.on_cancel then active.opts.on_cancel() end
end

local function close(cancelled)
  close_active(M.active, cancelled)
end

local function title(active)
  if active.win and vim.api.nvim_win_is_valid(active.win) then
    local heading = active.opts.title or "ACP instruction"
    vim.api.nvim_win_set_config(active.win, {
      title = (" %s · mode: %s · agent: %s · model: %s "):format(
        heading, active.action, active.agent, active.model and active.model.name or "default"
      ),
      title_pos = "center",
    })
  end
end

local function toggle_action()
  local active = M.active
  if not active or #active.actions < 2 then return end
  local index = 1
  for current, action in ipairs(active.actions) do if action == active.action then index = current; break end end
  active.action = active.actions[(index % #active.actions) + 1]
  title(active)
end

local function submit(action, scheduled)
  local active = M.active
  if not active then return end
  local instruction = table.concat(vim.api.nvim_buf_get_lines(active.buf, 0, -1, false), "\n")
  if action ~= "context" and instruction:match("^%s*$") then
    vim.notify("acp.nvim: instruction must not be empty", vim.log.levels.ERROR)
    return nil, "instruction must not be empty"
  end
  local callback, agent, model = active.opts.on_submit, active.agent, active.model and active.model.value or nil
  if scheduled then
    M.active = nil
    vim.bo[active.buf].modified = false
    vim.schedule(function()
      close_active(active, false)
      callback(instruction, action, agent, model)
    end)
  else
    close_active(active, false)
    callback(instruction, action, agent, model)
  end
  return true
end

function M.open(opts)
  if M.active then close(true) end
  local actions = opts.actions or { "run" }
  local width = math.min(80, math.max(40, vim.o.columns - 12))
  local height = math.min(12, math.max(6, math.floor(vim.o.lines * 0.25)))
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, ("acp://instruction/%d"):format(buf))
  vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].filetype = "acwrite", "wipe", "markdown"
  vim.bo[buf].swapfile = false
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(opts.initial or "", "\n", { plain = true }))
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor", style = "minimal", border = "rounded",
    width = width, height = height,
    row = math.floor((vim.o.lines - height) / 2) - 1,
    col = math.floor((vim.o.columns - width) / 2),
    title = " ACP instruction ", title_pos = "center",
    footer = #actions > 1 and " m mode · <C-a> agent · <C-m> model · <C-s>/:w submit "
      or " <C-a> agent · <C-m> model · <C-s>/:w submit ", footer_pos = "center",
  })
  M.active = {
    buf = buf, win = win, agent = opts.agent, model = model_option(opts.model),
    action = opts.action or actions[1], actions = actions, opts = opts,
  }
  title(M.active)
  vim.api.nvim_create_autocmd("BufWriteCmd", {
    buffer = buf,
    callback = function()
      local ok, err = submit(M.active and M.active.action or "run", true)
      if not ok then error("acp.nvim: " .. err) end
    end,
    desc = "Submit ACP instruction on :write",
  })
  vim.keymap.set("n", "<C-s>", function() submit(M.active.action) end, { buffer = buf, desc = "Submit ACP instruction" })
  vim.keymap.set("i", "<C-s>", function() submit(M.active.action) end, { buffer = buf, desc = "Submit ACP instruction" })
  if #actions > 1 then vim.keymap.set("n", "m", toggle_action, { buffer = buf, desc = "Toggle ACP action mode" }) end
  vim.keymap.set("n", "<C-a>", function()
    vim.ui.select(opts.agents, { prompt = "ACP agent", default = M.active.agent }, function(choice)
      if choice and M.active then
        M.active.agent = choice
        M.active.model = model_option(opts.models and opts.models[choice] or nil)
        title(M.active)
      end
    end)
  end, { buffer = buf, desc = "Choose ACP agent" })
  vim.keymap.set("n", "<C-m>", function()
    local active = M.active
    if not active or not active.opts.on_model then return end
    active.opts.on_model(active.agent, function(err, model)
      if not M.active or M.active ~= active then return end
      if err then vim.notify("acp.nvim: " .. err, vim.log.levels.ERROR); return end
      if model then active.model = model; title(active) end
    end)
  end, { buffer = buf, desc = "Choose ACP model" })
  vim.keymap.set("n", "<Esc>", function() close(true) end, { buffer = buf, desc = "Cancel ACP instruction" })
  vim.keymap.set("n", "q", function() close(true) end, { buffer = buf, desc = "Cancel ACP instruction" })
  vim.cmd("startinsert")
  return buf, win
end

return M

local Input = require("acp_nvim.ui.input")
local Session = require("acp_nvim.ui.session")

local M = {}

local function dependencies()
  local modules = {
    { "pickers", "telescope.pickers" },
    { "finders", "telescope.finders" },
    { "previewers", "telescope.previewers" },
    { "actions", "telescope.actions" },
    { "action_state", "telescope.actions.state" },
    { "config", "telescope.config" },
  }
  local result = {}
  local ok, value
  for _, definition in ipairs(modules) do
    local name, module = definition[1], definition[2]
    ok, value = pcall(require, module)
    if not ok then
      local reason = tostring(value):match("^[^\n]+") or "module unavailable"
      return nil, ("Telescope views require nvim-telescope/telescope.nvim; failed to load %s (%s). Install it or use ui.backend = 'native'"):format(module, reason)
    end
    result[name] = value
  end
  return result
end

function M.available()
  local deps, err = dependencies()
  return deps ~= nil, err
end

local function picker_options(state, title)
  return vim.tbl_deep_extend("force", {
    prompt_title = title,
    sorting_strategy = "ascending",
    layout_strategy = "horizontal",
    layout_config = {
      width = 0.9,
      height = 0.8,
      horizontal = { preview_width = 0.6 },
    },
  }, vim.deepcopy(state.config.ui.telescope))
end

local function context_entry(state, item)
  local snapshot, err = state.store:snapshot(item)
  local location = snapshot and ("%s:%d-%d"):format(vim.fn.fnamemodify(item.path, ":."), snapshot.start_line, snapshot.end_line)
    or (vim.fn.fnamemodify(item.path, ":.") .. " (stale)")
  local note = item.instruction and item.instruction:gsub("%s+", " ") or ""
  local display = ("%s %-4d %s%s"):format(item.staged and "[x]" or "[ ]", item.id, location, note ~= "" and (" — " .. note) or "")
  return {
    value = item,
    id = item.id,
    display = display,
    ordinal = table.concat({ location, note, snapshot and snapshot.text or err or "" }, " "),
  }
end

local function context_finder(state, deps)
  return deps.finders.new_table({
    results = state.store:list(),
    entry_maker = function(item) return context_entry(state, item) end,
  })
end

local function context_preview(state, item)
  local snapshot, err = state.store:snapshot(item)
  local lines = {
    "# Overall instruction",
    state.instruction ~= "" and state.instruction or "(not set)",
    "",
    "# Context instruction",
    item.instruction and item.instruction ~= "" and item.instruction or "(none)",
    "",
  }
  if not snapshot then
    lines[#lines + 1] = "# Stale context"
    lines[#lines + 1] = err
    return lines
  end
  lines[#lines + 1] = ("# %s:%d-%d"):format(item.path, snapshot.start_line, snapshot.end_line)
  vim.list_extend(lines, vim.split(snapshot.text, "\n", { plain = true }))
  return lines
end

local function current_context(state, deps)
  local entry = deps.action_state.get_selected_entry()
  return entry and entry.value and state.store:get(entry.value.id) or nil
end

local function edit_instruction(state)
  Input.open(vim.tbl_extend("force", vim.deepcopy(state.config.input), {
    prompt = "Overall instruction",
    default = state.instruction,
  }), function(value)
    if value ~= nil then state.instruction = value; M.refresh_context(state) end
  end)
end

function M.refresh_context(state)
  local picker = state.telescope_context_picker
  local prompt = state.telescope_context_prompt
  if not picker or not prompt or not vim.api.nvim_buf_is_valid(prompt) then
    state.telescope_context_picker, state.telescope_context_prompt = nil, nil
    return
  end
  local deps = dependencies()
  if deps then pcall(picker.refresh, picker, context_finder(state, deps), { reset_prompt = false }) end
end

function M.open_context(state)
  local deps, err = dependencies()
  if not deps then return nil, err end
  local opts = picker_options(state, "ACP context")
  local picker
  picker = deps.pickers.new(opts, {
    finder = context_finder(state, deps),
    sorter = deps.config.values.generic_sorter(opts),
    previewer = deps.previewers.new_buffer_previewer({
      title = "Context preview",
      define_preview = function(self, entry)
        vim.api.nvim_buf_set_lines(self.state.bufnr, 0, -1, false, context_preview(state, entry.value))
        vim.bo[self.state.bufnr].filetype = "acp-context"
      end,
    }),
    attach_mappings = function(prompt_bufnr, map)
      state.telescope_context_prompt = prompt_bufnr
      vim.api.nvim_create_autocmd("BufWipeout", {
        buffer = prompt_bufnr,
        once = true,
        callback = function()
          if state.telescope_context_prompt == prompt_bufnr then
            state.telescope_context_picker, state.telescope_context_prompt = nil, nil
          end
        end,
      })
      local function selected(callback)
        local item = current_context(state, deps)
        if item then callback(item); M.refresh_context(state) end
      end
      local function toggle() selected(function(item) state.store:stage(item.id, not item.staged) end) end
      local function stage_all(value) state.store:stage_all(value); M.refresh_context(state) end
      local function remove() selected(function(item) state.store:remove(item.id) end) end
      local function move(offset) selected(function(item) state.store:move(item.id, offset) end) end
      local function send() deps.actions.close(prompt_bufnr); state.send() end
      deps.actions.select_default:replace(function()
        local item = current_context(state, deps)
        if not item then return end
        local snapshot = state.store:snapshot(item)
        deps.actions.close(prompt_bufnr)
        vim.cmd.edit(vim.fn.fnameescape(item.path))
        vim.api.nvim_win_set_cursor(0, { snapshot and snapshot.start_line or item.start_line, 0 })
      end)
      map("i", "<Tab>", toggle); map("n", "<Tab>", toggle)
      map("i", "<C-s>", send); map("i", "<C-e>", function() edit_instruction(state) end)
      map("n", "x", toggle); map("n", "a", function() stage_all(true) end); map("n", "u", function() stage_all(false) end)
      map("n", "d", remove); map("n", "J", function() move(1) end); map("n", "K", function() move(-1) end)
      map("n", "e", function() edit_instruction(state) end); map("n", "s", send)
      return true
    end,
  })
  state.telescope_context_picker = picker
  picker:find()
  return picker
end

local function session_entry(entry)
  return {
    value = entry,
    id = entry.id,
    display = ("%-12s %s  %s"):format(entry.status, entry.id, entry.title or ""),
    ordinal = table.concat({ entry.status, entry.id, entry.title or "" }, " "),
  }
end

local function session_finder(state, workspace, deps)
  return deps.finders.new_table({
    results = state.manager:entries(workspace),
    entry_maker = session_entry,
  })
end

local function session_preview(state, entry)
  if entry.session then return Session.lines(state, entry.id) end
  local info = entry.info or {}
  return {
    "# ACP session " .. entry.id,
    "# Status: available",
    "# Workspace: " .. (info.cwd or state.dashboard_workspace or "unknown"),
    "",
    entry.title or info.title or "Historical session",
    "",
    "Press <CR> to load its transcript.",
  }
end

function M.refresh_sessions(state)
  local picker = state.telescope_session_picker
  local prompt = state.telescope_session_prompt
  local workspace = state.dashboard_workspace
  if not picker or not prompt or not workspace or not vim.api.nvim_buf_is_valid(prompt) then
    state.telescope_session_picker, state.telescope_session_prompt = nil, nil
    return
  end
  local deps = dependencies()
  if deps then pcall(picker.refresh, picker, session_finder(state, workspace, deps), { reset_prompt = false }) end
end

function M.open_sessions(state, workspace)
  local deps, err = dependencies()
  if not deps then return nil, err end
  state.dashboard_workspace = workspace
  local opts = picker_options(state, ("ACP sessions — %s"):format(state.config.harness))
  local picker
  picker = deps.pickers.new(opts, {
    finder = session_finder(state, workspace, deps),
    sorter = deps.config.values.generic_sorter(opts),
    previewer = deps.previewers.new_buffer_previewer({
      title = "Session preview",
      define_preview = function(self, selected)
        vim.api.nvim_buf_set_lines(self.state.bufnr, 0, -1, false, session_preview(state, selected.value))
        vim.bo[self.state.bufnr].filetype = "acp-session"
      end,
    }),
    attach_mappings = function(prompt_bufnr)
      state.telescope_session_prompt = prompt_bufnr
      vim.api.nvim_create_autocmd("BufWipeout", {
        buffer = prompt_bufnr,
        once = true,
        callback = function()
          if state.telescope_session_prompt == prompt_bufnr then
            state.telescope_session_picker, state.telescope_session_prompt = nil, nil
          end
        end,
      })
      deps.actions.select_default:replace(function()
        local selected = deps.action_state.get_selected_entry()
        local entry = selected and selected.value
        if not entry then return end
        deps.actions.close(prompt_bufnr)
        if entry.session then return Session.open(state, entry.id) end
        state.manager:attach(entry.id, workspace, function(attach_error)
          vim.schedule(function()
            if attach_error then vim.notify("acp.nvim: " .. attach_error, vim.log.levels.ERROR)
            else Session.open(state, entry.id) end
          end)
        end)
      end)
      return true
    end,
  })
  state.telescope_session_picker = picker
  picker:find()
  state.manager:discover(workspace, function(discovery_error)
    if discovery_error then vim.notify("acp.nvim: " .. discovery_error, vim.log.levels.ERROR)
    else vim.schedule(function() M.refresh_sessions(state) end) end
  end)
  return picker
end

return M

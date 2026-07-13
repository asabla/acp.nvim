local Session = require("acp_nvim.ui.session")
local SnacksUI = require("acp_nvim.ui.snacks")
local Workspace = require("acp_nvim.workspace")

local M = {}

local status_highlights = {
  running = "AcpNvimActive",
  idle = "AcpNvimStaged",
  available = "AcpNvimUnstaged",
  detached = "AcpNvimUnstaged",
  failed = "AcpNvimError",
  loading = "AcpNvimActive",
  empty = "AcpNvimStatus",
}

local function entry_workspace(entry)
  return (entry.session and entry.session.cwd) or (entry.info and entry.info.cwd)
end

local function picker_items(state, opts)
  local items = {}
  for _, entry in ipairs(state.dashboard_workspace and state.manager:entries(state.dashboard_workspace) or {}) do
    if not opts.filter or opts.filter(entry) then
      local cwd = entry_workspace(entry) or ""
      items[#items + 1] = {
        text = table.concat({ entry.status, entry.id, entry.title or "", cwd }, " "),
        id = entry.id,
        entry = entry,
        status = entry.status,
        title = entry.title or "",
        cwd = cwd,
      }
    end
  end
  if #items == 0 then
    local discovery = state.dashboard_workspace and state.manager.discovery and state.manager.discovery[state.dashboard_workspace] or nil
    local status, message = "empty", opts.empty_message or "No sessions reported by this harness"
    if not discovery or discovery.status == "loading" then
      status, message = "loading", "Discovering sessions…"
    elseif discovery.status == "failed" then
      status, message = "failed", discovery.error or "Session discovery failed"
    elseif discovery.status == "unsupported" then
      message = "Session discovery is not supported by this harness"
    end
    items[1] = { text = message, id = message, status = status, title = "", cwd = "", message = message }
  end
  return items
end

local function preview_lines(state, entry, action_help)
  if entry.session then return Session.lines(state, entry.id) end
  local info = entry.info or {}
  return {
    "# ACP session " .. entry.id,
    "# Status: available",
    "# Workspace: " .. (info.cwd or state.dashboard_workspace or "unknown"),
    "",
    entry.title or info.title or "Historical session",
    "",
    action_help or "Press <CR> to load its transcript.",
  }
end

local function open_entry(state, picker, item)
  local entry = item and item.entry
  if not entry then return end
  picker:close()
  if entry.session then
    local _, open_error = Session.open(state, entry.id)
    if open_error then vim.notify("acp.nvim: " .. open_error, vim.log.levels.ERROR) end
    return
  end
  state.manager:attach(entry.id, function(attach_error)
    vim.schedule(function()
      if attach_error then
        vim.notify("acp.nvim: " .. attach_error, vim.log.levels.ERROR)
      else
        local _, open_error = Session.open(state, entry.id)
        if open_error then vim.notify("acp.nvim: " .. open_error, vim.log.levels.ERROR) end
      end
    end)
  end)
end

function M.render(state)
  local picker = state.session_picker
  if not picker or picker.closed then return end
  picker.opts.items = picker_items(state, state.session_picker_options or {})
  picker:find({ refresh = true })
end

function M.open(state, workspace, opts)
  opts = opts or {}
  local snacks, dependency_error = SnacksUI.get()
  if not snacks then return nil, dependency_error end
  state.dashboard_workspace = workspace
  if state.session_picker and not state.session_picker.closed then
    state.session_picker:close()
  end
  local ui = state.config.ui.sessions
  local picker
  picker = snacks.picker.pick({
    title = opts.title or ("ACP sessions — %s"):format(state.config.harness),
    items = picker_items(state, opts),
    show_empty = true,
    format = function(item)
      return {
        { ("%-12s"):format(item.status), status_highlights[item.status] or "AcpNvimStatus" },
        { item.id, "AcpNvimTitle" },
        { item.title ~= "" and ("  " .. item.title) or "", "Comment" },
        { item.cwd and item.cwd ~= "" and ("  " .. item.cwd) or "", "Comment" },
      }
    end,
    preview = function(ctx)
      ctx.preview:set_title("Transcript")
      ctx.preview:set_lines(ctx.item.entry and preview_lines(state, ctx.item.entry, opts.action_help) or { "# ACP sessions", "", ctx.item.message })
      vim.bo[ctx.buf].filetype = "acp-session"
    end,
    confirm = function(selected_picker, item)
      if opts.on_select and item and item.entry then
        selected_picker:close(); opts.on_select(item.entry)
      else
        open_entry(state, selected_picker, item)
      end
    end,
    layout = {
      preset = "default",
      layout = { width = ui.width, height = ui.height },
    },
    on_close = function()
      if state.session_picker == picker then
        state.session_picker, state.session_picker_options = nil, nil
      end
    end,
  })
  state.session_picker, state.session_picker_options = picker, opts
  state.manager:discover(workspace, function(discovery_error)
    if discovery_error then
      vim.notify("acp.nvim: " .. discovery_error, vim.log.levels.ERROR)
    else
      vim.schedule(function() M.render(state) end)
    end
  end)
  return picker
end

function M.select(state, workspace, callback)
  local canonical_workspace = assert(Workspace.canonical(workspace))
  return M.open(state, canonical_workspace, {
    title = ("Send to ACP session — %s"):format(state.config.harness),
    empty_message = "No sessions reported for this workspace",
    action_help = "Press <CR> to send the staged message to this session.",
    filter = function(entry)
      local cwd = entry_workspace(entry)
      return cwd and Workspace.canonical(cwd) == canonical_workspace
    end,
    on_select = function(entry) callback(entry.id) end,
  })
end

return M

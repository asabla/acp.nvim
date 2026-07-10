local capabilities = require("acp_nvim.protocol.capabilities")

local M = {}

local function label(entry)
  return ("[%s] %s · %s · %s · %s · %s"):format(
    entry.provider, entry.updated_at or "unknown time", entry.cwd or "unknown project",
    entry.title or "untitled", entry.session_id, (entry.availability or "local") .. "/" .. (entry.source or "local")
  )
end

local function select(app, entries, prompt, callback)
  if app.config.session_picker then app.config.session_picker(entries, callback, { prompt = prompt, format = label }); return end
  vim.ui.select(entries, { prompt = prompt, format_item = label }, callback)
end

local function local_entries(app, filters)
  return app.sessions_index():all(filters)
end

function M.discover(app, filters, callback)
  filters = filters or {}
  local local_only = local_entries(app, filters)
  local connection, manager = app.state.connection, app.state.sessions
  if not connection or connection.process_state ~= "running" or connection.initialization_state ~= "initialized"
    or (filters.provider and filters.provider ~= connection.agent_name)
    or not capabilities.supports(connection.agent_capabilities, "sessionCapabilities.list") then
    callback(nil, local_only, "provider listing unavailable; showing local index")
    return
  end
  local ok, err = manager:list({ cwd = filters.cwd }, function(list_error, provider_entries)
    if list_error then callback(nil, local_only, "provider listing failed; showing local index: " .. list_error); return end
    local by_key = {}
    for _, entry in ipairs(provider_entries) do by_key[entry.provider .. "\0" .. entry.session_id] = entry end
    for _, entry in ipairs(local_only) do
      local key = entry.provider .. "\0" .. entry.session_id
      if not by_key[key] then by_key[key] = entry end
    end
    local merged = {}
    for _, entry in pairs(by_key) do
      local query = filters.query and filters.query:lower()
      if (not query or (entry.title or ""):lower():find(query, 1, true) or entry.session_id:lower():find(query, 1, true)) then merged[#merged + 1] = entry end
    end
    table.sort(merged, function(a, b) return (a.updated_at or "") > (b.updated_at or "") end)
    callback(nil, merged)
  end)
  if not ok then callback(err, local_only) end
end

local function with_connection(app, entry, callback)
  app.ensure_connection(entry.provider, function(err)
    if err then callback(err); return end
    callback(nil, app.state.sessions)
  end)
end

function M.load(app, entry)
  with_connection(app, entry, function(err, manager)
    if err then app.notify(err, vim.log.levels.ERROR); return end
    local ok, load_err = manager:load(entry.session_id, entry.cwd, function(load_error)
      if load_error then app.notify(load_error, vim.log.levels.ERROR) else app.transcript(); app.notify("session loaded") end
    end)
    if not ok then
      app.notify(load_err, vim.log.levels.WARN)
      if entry.transcript_cached then M.open_cached(app, entry) end
    end
  end)
end

function M.resume(app, entry)
  with_connection(app, entry, function(err, manager)
    if err then app.notify(err, vim.log.levels.ERROR); return end
    local ok, resume_err = manager:resume(entry.session_id, entry.cwd, function(resume_error)
      if resume_error then app.notify(resume_error, vim.log.levels.ERROR) else app.notify("session resumed") end
    end)
    if not ok then app.notify(resume_err, vim.log.levels.WARN) end
  end)
end

function M.open_cached(app, entry)
  local events, err = app.sessions_index():cached_transcript(entry.provider, entry.session_id)
  if err then app.notify(err, vim.log.levels.ERROR); return end
  app.state.transcript:restore(events)
  app.transcript()
end

local function session_actions(app, entry)
  local actions = {
    "Load transcript", "Resume without replay", "Open project directory",
    "Copy session ID", "Open cached transcript", "Remove local index entry",
  }
  vim.ui.select(actions, { prompt = "Session action" }, function(action)
    if action == "Load transcript" then M.load(app, entry)
    elseif action == "Resume without replay" then M.resume(app, entry)
    elseif action == "Open project directory" then vim.cmd.edit(vim.fn.fnameescape(entry.cwd))
    elseif action == "Copy session ID" then vim.fn.setreg("+", entry.session_id); app.notify("session ID copied")
    elseif action == "Open cached transcript" then M.open_cached(app, entry)
    elseif action == "Remove local index entry" then
      local ok, err = app.sessions_index():remove(entry.provider, entry.session_id)
      if not ok then app.notify(err, vim.log.levels.ERROR) else app.notify("local session entry removed") end
    end
  end)
end

function M.open(app)
  vim.ui.select({ "Current project", "All projects" }, { prompt = "Session scope" }, function(scope)
    if not scope then return end
    local providers = { "All providers" }
    vim.list_extend(providers, require("acp_nvim.agents").names(app.config))
    vim.ui.select(providers, { prompt = "Session provider" }, function(provider)
      if not provider then return end
      vim.ui.input({ prompt = "Title or session ID filter (optional): " }, function(query)
        if query == nil then return end
        local filters = {
          cwd = scope == "Current project" and require("acp_nvim.persistence").project_root() or nil,
          provider = provider ~= "All providers" and provider or nil,
          query = query ~= "" and query or nil,
        }
        M.discover(app, filters, function(err, entries, warning)
          if err then app.notify(err, vim.log.levels.ERROR); return end
          if warning then app.notify(warning, vim.log.levels.WARN) end
          select(app, entries, "ACP sessions", function(entry) if entry then session_actions(app, entry) end end)
        end)
      end)
    end)
  end)
end

function M.choose(app, prompt, callback)
  local entries = local_entries(app, {})
  select(app, entries, prompt, callback)
end

return M

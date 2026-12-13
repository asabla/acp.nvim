local M = {}

function M.new(config, refresh)
  local pending, active = {}, nil
  local permissions = { counts = {} }

  local function changed()
    refresh()
    if config.permission_presentation == "auto" and not active and pending[1] then
      vim.schedule(function()
        if not active and pending[1] then permissions.present(pending[1].params.sessionId) end
      end)
    end
  end

  local function remove(index)
    local request = table.remove(pending, index)
    if request == active then active = nil end
    local id = request.params.sessionId
    local remaining = permissions.counts[id] - 1
    permissions.counts[id] = remaining > 0 and remaining or nil
    return request
  end

  function permissions.push(params, reply, cwd)
    local id = params.sessionId
    pending[#pending + 1] = { params = params, reply = reply, cwd = cwd }
    permissions.counts[id] = (permissions.counts[id] or 0) + 1
    if config.permission_presentation == "notify" then
      vim.notify("ACP session " .. id .. " is waiting for permission. Press p in its transcript.")
    end
    changed()
  end

  function permissions.present(id)
    if active then return end
    for _, request in ipairs(pending) do
      local params = request.params
      if params.sessionId == id then
        active = request
        local tool = params.toolCall or {}
        local details = { config.harness, "[" .. id .. "]", tool.title or tool.kind or tool.toolCallId or "Permission required" }
        if request.cwd then details[#details + 1] = request.cwd end
        for _, location in ipairs(tool.locations or {}) do details[#details + 1] = location.path end
        vim.ui.select(params.options or {}, {
          prompt = table.concat(details, " "):gsub("%s+", " "),
          format_item = function(item) return item.name or item.kind or item.optionId end,
        }, function(choice)
          if active ~= request then return end
          for index, item in ipairs(pending) do
            if item == request then remove(index); break end
          end
          local outcome = choice and { outcome = "selected", optionId = choice.optionId } or { outcome = "cancelled" }
          request.reply({ outcome = outcome })
          changed()
        end)
        return
      end
    end
    vim.notify("acp.nvim: this session has no pending permission", vim.log.levels.INFO)
  end

  -- A cancelled turn still has a live peer. A disconnected peer cannot receive replies.
  function permissions.clear(id)
    if not pending[1] or (id and not permissions.counts[id]) then return end
    local index = 1
    while index <= #pending do
      if not id or pending[index].params.sessionId == id then
        local request = remove(index)
        if id then request.reply({ outcome = { outcome = "cancelled" } }) end
      else index = index + 1 end
    end
    changed()
  end

  return permissions
end

return M

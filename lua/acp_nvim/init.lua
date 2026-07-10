local config_module = require("acp_nvim.config")
local agents = require("acp_nvim.agents")
local Connection = require("acp_nvim.transport.connection")
local Manager = require("acp_nvim.sessions.manager")
local Transcript = require("acp_nvim.sessions.transcript")
local transcript_ui = require("acp_nvim.ui.transcript")

local M = {}
local initial_config = assert(config_module.resolve())
M.config = initial_config
M.state = { connection = nil, sessions = nil, transcript = Transcript.new() }
transcript_ui.attach(M.state.transcript)

local levels = { trace = 0, debug = 1, info = 2, warn = 3, error = 4 }
local function notify(message, level)
  vim.notify("acp.nvim: " .. message, level or vim.log.levels.INFO)
end

function M.setup(opts)
  local config, err = config_module.resolve(opts)
  if not config then error("acp.nvim: " .. err, 2) end
  M.config = config
  return M
end

function M.start(agent_name, callback)
  if M.state.connection and M.state.connection.process_state ~= "stopped" then
    local err = "an agent connection is already running; use :AcpStop first"
    notify(err, vim.log.levels.ERROR); return nil, err
  end
  local name = agent_name ~= "" and agent_name or M.config.default_agent
  local agent, err = agents.get(M.config, name)
  if not agent then notify(err, vim.log.levels.ERROR); return nil, err end
  local connection
  connection = Connection.new({
    agent_name = agent.name,
    command = agent.command,
    cwd = vim.fn.getcwd(),
    timeout = M.config.request_timeout,
    on_event = function(kind, data)
      if kind == "session_update" and M.state.sessions then M.state.sessions:handle_update(data)
      elseif kind == "error" then
        M.state.transcript:add("error", { text = data.message })
        notify(data.message, vim.log.levels.ERROR)
      elseif kind == "stderr" and levels[M.config.log_level] <= levels.debug then
        M.state.transcript:add("status", { text = "stderr: " .. data.text:gsub("%s+$", "") })
      elseif kind == "exit" and M.state.sessions then M.state.sessions:on_connection_exit(data) end
    end,
  })
  M.state.connection = connection
  M.state.sessions = Manager.new(connection, M.state.transcript)
  local ok, start_err = connection:start(function(init_err)
    if init_err then if callback then callback(init_err) end; return end
    M.state.sessions:create(connection.cwd, function(session_err, session)
      if session_err then notify(session_err, vim.log.levels.ERROR)
      else
        notify(("started %s session %s"):format(name, session.id))
        transcript_ui.open()
      end
      if callback then callback(session_err, session) end
    end)
  end)
  if not ok then notify(start_err, vim.log.levels.ERROR); return nil, start_err end
  notify("starting " .. name .. "…")
  return true
end

function M.prompt(text, callback)
  if not M.state.sessions then local err = "no ACP connection; run :AcpStart first"; notify(err, vim.log.levels.ERROR); return nil, err end
  local id, err = M.state.sessions:prompt(text, callback)
  if not id then notify(err, vim.log.levels.ERROR); return nil, err end
  transcript_ui.open()
  return id
end

function M.cancel()
  if not M.state.sessions then local err = "no ACP connection; run :AcpStart first"; notify(err, vim.log.levels.ERROR); return nil, err end
  local ok, err = M.state.sessions:cancel()
  if not ok then notify(err, vim.log.levels.ERROR); return nil, err end
  notify("cancellation requested")
  return true
end

function M.stop()
  local connection = M.state.connection
  if not connection or connection.process_state == "stopped" then
    local err = "no running ACP connection"; notify(err, vim.log.levels.ERROR); return nil, err
  end
  local ok, err = connection:stop()
  if not ok then notify(err, vim.log.levels.ERROR); return nil, err end
  notify("stopping " .. connection.agent_name .. "…")
  return true
end

function M.transcript() return transcript_ui.open() end
function M.status() return require("acp_nvim.ui.status").format(M.state) end

return M

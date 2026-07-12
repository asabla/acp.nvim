local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.runtimepath:prepend(root)

local count, failures = 0, 0

local function equal(actual, expected, message)
  if not vim.deep_equal(actual, expected) then
    error((message or "values differ") .. "\nexpected: " .. vim.inspect(expected) .. "\nactual: " .. vim.inspect(actual), 2)
  end
end

local function truthy(value, message)
  if not value then error(message or "expected truthy value", 2) end
end

local function wait_for(predicate, message)
  truthy(vim.wait(3000, predicate, 10), message or "timed out")
end

local function test(name, callback)
  count = count + 1
  local ok, err = xpcall(callback, debug.traceback)
  if ok then io.stdout:write(("ok %d - %s\n"):format(count, name))
  else failures = failures + 1; io.stderr:write(("not ok %d - %s\n%s\n"):format(count, name, err)) end
end

test("configuration validates the first-release surface", function()
  local Config = require("acp_nvim.config")
  local config = assert(Config.resolve({ harness = "codex", model = "gpt-test", session_policy = "new" }))
  equal(config.harness, "codex"); equal(config.model, "gpt-test"); equal(config.session_policy, "new")
  equal(config.input, { width = 80, max_height = 0.8 })
  equal(config.ui, { backend = "native", telescope = {} })
  local invalid, err = Config.resolve({ harness = "missing" })
  equal(invalid, nil); truthy(err:find("unknown harness", 1, true))
  invalid, err = Config.resolve({ permission_presentation = "hidden" })
  equal(invalid, nil); truthy(err:find("permission_presentation", 1, true))
  invalid, err = Config.resolve({ input = { width = 0 } })
  equal(invalid, nil); truthy(err:find("input.width", 1, true))
  invalid, err = Config.resolve({ ui = { backend = "unknown" } })
  equal(invalid, nil); truthy(err:find("ui.backend", 1, true))
end)

test("harness identifiers resolve to installed ACP executables", function()
  local Harnesses = require("acp_nvim.harnesses")
  equal(assert(Harnesses.get("opencode")).command, { "opencode", "acp" })
  equal(assert(Harnesses.get("codex")).command, { "codex-acp" })
  local unsupported, err = Harnesses.get("claudecode")
  equal(unsupported, nil); truthy(err:find("unknown harness", 1, true))
end)

test("framing handles partial and multiple messages", function()
  local lines = {}
  local framing = require("acp_nvim.transport.framing").new(function(line) lines[#lines + 1] = line end)
  framing:push('{"one":')
  equal(lines, {})
  framing:push('1}\n\n{"two":2}\n')
  equal(lines, { '{"one":1}', '{"two":2}' })
end)

test("JSON-RPC correlates out-of-order responses", function()
  local sent, values = {}, {}
  local rpc = require("acp_nvim.transport.jsonrpc").new({ send = function(message) sent[#sent + 1] = message; return true end })
  local first = rpc:request("first", {}, function(err, result) equal(err, nil); values.first = result end)
  local second = rpc:request("second", {}, function(err, result) equal(err, nil); values.second = result end)
  rpc:handle(vim.json.encode({ jsonrpc = "2.0", id = second, result = 2 }))
  rpc:handle(vim.json.encode({ jsonrpc = "2.0", id = first, result = 1 }))
  equal(values, { first = 1, second = 2 }); equal(next(rpc.pending), nil)
end)

test("malformed JSON does not prevent later notifications", function()
  local errors, notified = 0, false
  local rpc = require("acp_nvim.transport.jsonrpc").new({
    send = function() return true end,
    on_error = function() errors = errors + 1 end,
  })
  rpc:on_notification("event", function() notified = true end)
  equal(rpc:handle("{broken"), nil)
  truthy(rpc:handle(vim.json.encode({ jsonrpc = "2.0", method = "event", params = {} })))
  equal(errors, 1); equal(notified, true)
end)

test("JSON-RPC serves incoming requests", function()
  local sent = {}
  local rpc = require("acp_nvim.transport.jsonrpc").new({ send = function(message) sent[#sent + 1] = message; return true end })
  rpc:on_request("question", function(params) return { answer = params.value } end)
  rpc:handle(vim.json.encode({ jsonrpc = "2.0", id = 9, method = "question", params = { value = 42 } }))
  equal(sent[1], { jsonrpc = "2.0", id = 9, result = { answer = 42 } })
end)

test("ACP client initializes a real subprocess and receives updates", function()
  local Client = require("acp_nvim.protocol.client")
  local started, response, update
  local client = Client.new({
    command = { vim.v.progpath, "--clean", "--headless", "-l", root .. "/tests/fixtures/fake_acp.lua" },
    cwd = root,
    timeout = 1000,
    on_update = function(value) update = value end,
  })
  assert(client:start(function(err) started = err or true end))
  wait_for(function() return started ~= nil end, "client did not initialize")
  equal(started, true); equal(client.state, "ready"); equal(client.info.name, "fake-acp")
  assert(client:request("test/emit", {}, function(err, result) equal(err, nil); response = result end))
  wait_for(function() return response ~= nil and update ~= nil end, "client did not receive response and update")
  equal(response, { ok = true }); equal(update.sessionId, "s1")
  assert(client:stop())
  wait_for(function() return client.state == "disconnected" end, "client did not stop")
end)

test("contexts follow edits, freeze staged content, and preserve unstaged items", function()
  local Store = require("acp_nvim.context.store")
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. ".lua")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "two", "three" })
  local store = Store.new()
  local first = assert(store:add(buf, 2, 2))
  local second = assert(store:add(buf, 3, 3, "rename this"))
  assert(store:stage(second.id))
  vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "zero" })
  local frozen = assert(store:freeze_staged())
  equal(#frozen, 1); equal(frozen[1].start_line, 4); equal(frozen[1].text, "three")
  store:consume({ second.id })
  equal(#store:list(), 1); equal(store:list()[1].id, first.id)
  vim.api.nvim_buf_delete(buf, { force = true })
end)

test("contexts can be removed from an intersecting source range", function()
  local Store = require("acp_nvim.context.store")
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. ".lua")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "two", "three", "four" })
  local store = Store.new(); assert(store:add(buf, 1, 2)); assert(store:add(buf, 4, 4))
  equal(store:remove_range(buf, 2, 3), 1); equal(#store:list(), 1); equal(store:snapshot(store:list()[1]).text, "four")
  equal(store:remove_range(buf, 1, 3), 0)
  vim.api.nvim_buf_delete(buf, { force = true })
end)

test("prompt construction includes local instructions and diagnostics", function()
  local prompt = assert(require("acp_nvim.context.prompt").build("Refactor", {{
    path = "/tmp/main.lua", start_line = 2, end_line = 3, text = "x\ny",
    instruction = "extract this", diagnostics = { "unused local" },
  }}, "/tmp"))
  truthy(prompt:find("Refactor", 1, true)); truthy(prompt:find("Local instruction: extract this", 1, true))
  truthy(prompt:find("unused local", 1, true)); truthy(prompt:find("x\ny", 1, true))
end)

test("transcripts collapse tools and join streamed agent text", function()
  local transcript = require("acp_nvim.sessions.transcript").new()
  transcript:update({ sessionUpdate = "agent_message_chunk", content = { text = "hel" } })
  transcript:update({ sessionUpdate = "agent_message_chunk", content = { text = "lo" } })
  transcript:update({ sessionUpdate = "tool_call", toolCallId = "t1", title = "Reading", status = "in_progress" })
  transcript:update({ sessionUpdate = "tool_call_update", toolCallId = "t1", status = "completed" })
  equal(transcript.events[1], { type = "agent", text = "hello" }); equal(transcript.tool_count, 1); equal(transcript:activity(), nil)
end)

test("transcript replay replaces identified history without duplicates", function()
  local transcript = require("acp_nvim.sessions.transcript").new()
  transcript:add_user("Do the work")
  transcript:update({ sessionUpdate = "agent_message_chunk", messageId = "agent-1", content = { text = "hello" } })
  transcript:update({ sessionUpdate = "tool_call", toolCallId = "tool-1", title = "Read", status = "completed" })
  transcript:begin_replay()
  transcript:update({ sessionUpdate = "user_message_chunk", messageId = "user-1", content = { text = "Do the work\n\nProject context" } })
  transcript:update({ sessionUpdate = "agent_message_chunk", messageId = "agent-1", content = { text = "hel" } })
  transcript:update({ sessionUpdate = "agent_message_chunk", messageId = "agent-1", content = { text = "lo" } })
  transcript:update({ sessionUpdate = "tool_call", toolCallId = "tool-1", title = "Read", status = "completed" })
  transcript:update({ sessionUpdate = "available_commands_update" })
  transcript:update({ sessionUpdate = "available_commands_update" })
  transcript:end_replay()
  equal(#transcript.events, 3)
  equal(transcript.events[1].text, "Do the work\n\nProject context")
  equal(transcript.message_events["agent-1"].text, "hello")
  equal(transcript.tool_count, 1)
end)

test("transcript replay replaces anonymous history without duplicates", function()
  local transcript = require("acp_nvim.sessions.transcript").new()
  transcript:add_user("Do the work")
  transcript:update({ sessionUpdate = "agent_message_chunk", content = { text = "hello" } })
  transcript:begin_replay()
  transcript:update({ sessionUpdate = "user_message_chunk", content = { text = "Do the work" } })
  transcript:update({ sessionUpdate = "agent_message_chunk", content = { text = "hel" } })
  transcript:update({ sessionUpdate = "agent_message_chunk", content = { text = "lo" } })
  transcript:end_replay()
  equal(#transcript.events, 2)
  equal(transcript.events[1], { type = "user", text = "Do the work" })
  equal(transcript.events[2], { type = "agent", text = "hello" })
end)

test("structured harness diffs are retained and rendered", function()
  local transcript = require("acp_nvim.sessions.transcript").new()
  transcript:update({ sessionUpdate = "tool_call", toolCallId = "edit", title = "Edit", status = "completed", content = {
    { type = "diff", path = "/tmp/a.lua", oldText = "old\n", newText = "new\n" },
  } })
  transcript:update({ sessionUpdate = "plan", entries = { { status = "in_progress", content = "Change the file" } } })
  equal(transcript.diff_order, { "/tmp/a.lua" }); equal(transcript.diffs["/tmp/a.lua"].newText, "new\n")
  local buf = vim.api.nvim_create_buf(false, true)
  local state = { manager = { sessions = { s = { id = "s", status = "idle", transcript = transcript } } }, session_bufs = { s = buf } }
  require("acp_nvim.ui.session").render(state, "s")
  local rendered = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
  truthy(rendered:find("## Changes", 1, true)); truthy(rendered:find("+new", 1, true)); truthy(rendered:find("Change the file", 1, true))
  truthy(#vim.api.nvim_buf_get_extmarks(buf, require("acp_nvim.highlights").namespace, 0, -1, { details = true }) > 0, "session view has no highlights")
  vim.api.nvim_buf_delete(buf, { force = true })
end)

test("session dashboard highlights titles and statuses", function()
  local buf = vim.api.nvim_create_buf(false, true)
  local entries = {
    { id = "running-session", status = "running" }, { id = "idle-session", status = "idle" },
    { id = "available-session", status = "available", title = "History" },
  }
  local state = {
    dashboard_buf = buf, dashboard_workspace = "/tmp/project", config = { harness = "opencode" },
    manager = { discovery = { ["/tmp/project"] = { status = "ready" } }, entries = function() return entries end },
  }
  require("acp_nvim.ui.dashboard").render(state)
  truthy(#vim.api.nvim_buf_get_extmarks(buf, require("acp_nvim.highlights").namespace, 0, -1, { details = true }) >= 4)
  vim.api.nvim_buf_delete(buf, { force = true })
end)

test("multiline input keeps its width and grows only to its maximum height", function()
  local result
  local input = require("acp_nvim.ui.input").open({
    prompt = "Context instruction", width = 40, max_height = 4, default = "",
  }, function(value) result = value end)
  local initial = vim.api.nvim_win_get_config(input.win)
  equal(initial.width, 40); equal(initial.height, 1)
  vim.api.nvim_buf_set_lines(input.buf, 0, -1, false, { "one", "two", "three" })
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = input.buf })
  equal(vim.api.nvim_win_get_config(input.win).height, 3)
  local text = string.rep("word ", 40)
  vim.api.nvim_buf_set_lines(input.buf, 0, -1, false, { text })
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = input.buf })
  local grown = vim.api.nvim_win_get_config(input.win)
  equal(grown.width, 40); equal(grown.height, 4)
  vim.fn.maparg("<C-s>", "n", false, true).callback()
  equal(result, text)
  equal(vim.api.nvim_win_is_valid(input.win), false)

  local cancellations = 0
  local cancelled = require("acp_nvim.ui.input").open({
    prompt = "Overall instruction", width = 40, max_height = 4,
  }, function(value) equal(value, nil); cancellations = cancellations + 1 end)
  vim.fn.maparg("q", "n", false, true).callback()
  equal(cancellations, 1); equal(vim.api.nvim_win_is_valid(cancelled.win), false)
end)

test("telescope backend fails clearly when the optional dependency is absent", function()
  local config = assert(require("acp_nvim.config").resolve({ ui = { backend = "telescope" } }))
  local state = { config = config, store = require("acp_nvim.context.store").new() }
  local picker, err = require("acp_nvim.ui.telescope").open_context(state)
  equal(picker, nil); truthy(err:find("require nvim%-telescope/telescope.nvim"))
end)

test("health reports a configured but unavailable telescope backend", function()
  local app = require("acp_nvim")
  local original_state, original_health = app._state, vim.health
  local messages = { ok = {}, error = {} }
  vim.health = {
    start = function() end,
    info = function() end,
    ok = function(message) messages.ok[#messages.ok + 1] = message end,
    error = function(message) messages.error[#messages.error + 1] = message end,
  }
  app._state = { config = assert(require("acp_nvim.config").resolve({ ui = { backend = "telescope" } })) }
  require("acp_nvim.health").check()
  app._state, vim.health = original_state, original_health
  local reported = false
  for _, message in ipairs(messages.error) do if message:find("telescope.nvim is unavailable", 1, true) then reported = true end end
  truthy(reported, "health omitted the missing Telescope backend")
end)

test("telescope context and session pickers project state and invoke actions", function()
  local module_names = {
    "telescope.pickers", "telescope.finders", "telescope.previewers", "telescope.actions",
    "telescope.actions.state", "telescope.config",
  }
  local saved = {}; for _, name in ipairs(module_names) do saved[name] = package.loaded[name] end
  local selected, select_handler, closed = nil, nil, {}
  local created = {}
  local actions = {
    close = function(prompt) closed[#closed + 1] = prompt; if vim.api.nvim_buf_is_valid(prompt) then vim.api.nvim_buf_delete(prompt, { force = true }) end end,
    select_default = { replace = function(_, callback) select_handler = callback end },
  }
  package.loaded["telescope.actions"] = actions
  package.loaded["telescope.actions.state"] = { get_selected_entry = function() return selected end }
  package.loaded["telescope.finders"] = { new_table = function(opts) return opts end }
  package.loaded["telescope.previewers"] = { new_buffer_previewer = function(opts) return opts end }
  package.loaded["telescope.config"] = { values = { generic_sorter = function() return {} end } }
  package.loaded["telescope.pickers"] = { new = function(opts, spec)
    local picker = { opts = opts, spec = spec, maps = {}, refreshes = 0 }
    function picker:find()
      self.prompt = vim.api.nvim_create_buf(false, true)
      local function map(mode, lhs, callback) self.maps[mode .. ":" .. lhs] = callback end
      assert(self.spec.attach_mappings(self.prompt, map))
    end
    function picker:refresh(finder) self.spec.finder = finder; self.refreshes = self.refreshes + 1 end
    created[#created + 1] = picker; return picker
  end }

  local ok, failure = xpcall(function()
    local config = assert(require("acp_nvim.config").resolve({ ui = { backend = "telescope", telescope = { layout_strategy = "vertical" } } }))
    local Store = require("acp_nvim.context.store")
    local source = vim.api.nvim_create_buf(true, false)
    local path = vim.fn.tempname() .. ".lua"
    vim.api.nvim_buf_set_name(source, path); vim.api.nvim_buf_set_lines(source, 0, -1, false, { "local one = 1", "return one" })
    local store = Store.new(); local context = assert(store:add(source, 1, 2, "keep the return"))
    local sends = 0
    local state = {
      config = config, store = store, instruction = "Refactor", session_bufs = {}, permissions = {},
      send = function() sends = sends + 1 end,
      present_permission = function() end,
    }
    local Backend = require("acp_nvim.ui.backend")
    local context_picker = assert(Backend.open_context(state))
    equal(context_picker.opts.layout_strategy, "vertical")
    equal(context_picker.opts.layout_config.preview_width, nil)
    equal(context_picker.opts.layout_config.horizontal.preview_width, 0.6)
    selected = context_picker.spec.finder.entry_maker(context)
    context_picker.maps["n:x"](); equal(context.staged, true); truthy(context_picker.refreshes > 0)
    local preview_buf = vim.api.nvim_create_buf(false, true)
    context_picker.spec.previewer.define_preview({ state = { bufnr = preview_buf } }, selected)
    local preview = table.concat(vim.api.nvim_buf_get_lines(preview_buf, 0, -1, false), "\n")
    truthy(preview:find("Refactor", 1, true)); truthy(preview:find("keep the return", 1, true)); truthy(preview:find("local one", 1, true))
    context_picker.maps["n:s"](); equal(sends, 1); equal(#closed, 1)
    vim.api.nvim_buf_delete(preview_buf, { force = true }); vim.api.nvim_buf_delete(source, { force = true })

    local Transcript = require("acp_nvim.sessions.transcript")
    local transcript = Transcript.new(); transcript:update({ sessionUpdate = "agent_message_chunk", content = { text = "working" } })
    local sessions = { live = { id = "live", cwd = "/tmp/project", status = "idle", connection_state = "attached", queue = {}, transcript = transcript } }
    local manager = { sessions = sessions, discovery = {} }
    function manager:entries() return {
      { id = "live", status = "idle", session = sessions.live },
      { id = "history", status = "available", title = "Earlier", info = { cwd = "/tmp/project" } },
    } end
    function manager:discover(_, callback) callback(nil, {}) end
    function manager:attach(id, workspace, callback)
      sessions[id] = { id = id, cwd = workspace, status = "idle", connection_state = "attached", queue = {}, transcript = Transcript.new() }
      callback(nil, sessions[id])
    end
    function manager:cancel() return true end
    function manager:cancel_queued() return true end
    state.manager = manager
    local session_picker = assert(Backend.open_sessions(state, "/tmp/project"))
    equal(state.dashboard_workspace, "/tmp/project")
    equal(session_picker.opts.layout_config.preview_width, nil)
    local entries = session_picker.spec.finder.results
    selected = session_picker.spec.finder.entry_maker(entries[1])
    preview_buf = vim.api.nvim_create_buf(false, true)
    session_picker.spec.previewer.define_preview({ state = { bufnr = preview_buf } }, selected)
    preview = table.concat(vim.api.nvim_buf_get_lines(preview_buf, 0, -1, false), "\n")
    truthy(preview:find("working", 1, true), "session preview omitted transcript text")
    wait_for(function() return session_picker.refreshes > 0 end, "session picker did not refresh after discovery")
    selected = session_picker.spec.finder.entry_maker(entries[2]); select_handler()
    wait_for(function() return vim.api.nvim_buf_get_name(0) == "acp://session/history" end, "historical session was not attached")
    truthy(sessions.history); vim.api.nvim_buf_delete(preview_buf, { force = true })
    vim.api.nvim_buf_delete(vim.api.nvim_get_current_buf(), { force = true })
  end, debug.traceback)
  for _, name in ipairs(module_names) do package.loaded[name] = saved[name] end
  if not ok then error(failure) end
end)

test("workspace resolution canonicalizes paths and rejects mixed projects", function()
  local Workspace = require("acp_nvim.workspace")
  equal(Workspace.canonical("/tmp"), vim.uv.fs_realpath("/tmp"))
  local first, second = vim.fn.tempname(), vim.fn.tempname()
  vim.fn.mkdir(first .. "/.git", "p"); vim.fn.mkdir(second .. "/.git", "p")
  local resolved = assert(Workspace.resolve({ first .. "/a.lua" }, "/tmp"))
  equal(resolved, assert(Workspace.canonical(first)))
  local mixed, err = Workspace.resolve({ first .. "/a.lua", second .. "/b.lua" }, "/tmp")
  equal(mixed, nil); truthy(err:find("multiple workspaces", 1, true))
  vim.fn.delete(first, "rf"); vim.fn.delete(second, "rf")
end)

test("clean buffers refresh from harness-provided disk changes", function()
  local path = vim.fn.tempname()
  vim.fn.writefile({ "old" }, path)
  local buf = vim.fn.bufadd(path); vim.fn.bufload(buf); vim.bo[buf].modified = false
  vim.fn.writefile({ "new" }, path)
  require("acp_nvim.buffers.reconcile").reconcile({ path = path, oldText = "old", newText = "new" })
  equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "new" }); equal(vim.bo[buf].modified, false)
  vim.api.nvim_buf_delete(buf, { force = true }); vim.uv.fs_unlink(path)
end)

test("dirty buffers are preserved when reconciliation is declined", function()
  local path = vim.fn.tempname()
  vim.fn.writefile({ "old" }, path)
  local buf = vim.fn.bufadd(path); vim.fn.bufload(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "my unsaved edit" }); vim.bo[buf].modified = true
  vim.fn.writefile({ "agent edit" }, path)
  local original_select = vim.ui.select
  vim.ui.select = function(_, _, callback) callback("Keep buffer") end
  require("acp_nvim.buffers.reconcile").reconcile({ path = path, oldText = "old", newText = "agent edit" })
  vim.ui.select = original_select
  equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "my unsaved edit" }); equal(vim.bo[buf].modified, true)
  vim.api.nvim_buf_delete(buf, { force = true }); vim.uv.fs_unlink(path)
end)

test("non-overlapping disk and buffer edits merge without overwriting either", function()
  if vim.fn.executable("git") ~= 1 then return end
  local path = vim.fn.tempname()
  vim.fn.writefile({ "one", "middle", "three" }, path)
  local buf = vim.fn.bufadd(path); vim.fn.bufload(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "ONE", "middle", "three" }); vim.bo[buf].modified = true
  vim.fn.writefile({ "one", "middle", "THREE" }, path)
  local original_select = vim.ui.select
  vim.ui.select = function(_, _, callback) callback("Merge changes") end
  require("acp_nvim.buffers.reconcile").reconcile({ path = path, oldText = "one\nmiddle\nthree", newText = "one\nmiddle\nTHREE" })
  wait_for(function() return vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "ONE", "middle", "THREE" }) end, "three-way merge did not complete")
  vim.ui.select = original_select
  equal(vim.bo[buf].modified, true)
  vim.api.nvim_buf_delete(buf, { force = true }); vim.uv.fs_unlink(path)
end)

test("session manager reuses a session and applies the configured model", function()
  local calls, pending_prompt = {}, {}
  local fake = { state = "disconnected" }
  function fake:start(cb) self.state = "ready"; cb(); return true end
  function fake:request(method, params, cb)
    calls[#calls + 1] = { method = method, params = params }
    if method == "session/new" then cb(nil, { sessionId = "s1", configOptions = { { id = "model", category = "model" } } })
    elseif method == "session/set_config_option" then cb(nil, {})
    elseif method == "session/prompt" then pending_prompt[#pending_prompt + 1] = cb end
    return #calls
  end
  function fake:notify() return true end
  function fake:stop() self.state = "disconnected"; return true end
  local config = assert(require("acp_nvim.config").resolve({ model = "openai/gpt-test", idle_timeout = 0 }))
  local manager = require("acp_nvim.sessions.manager").new(config, { client_factory = function() return fake end })
  local accepted = {}
  manager:enqueue({ instruction = "one", prompt = "first" }, function(err, id) equal(err, nil); accepted[#accepted + 1] = id end)
  manager:enqueue({ instruction = "two", prompt = "second" }, function(err, id) equal(err, nil); accepted[#accepted + 1] = id end)
  equal(accepted, { "s1", "s1" }); equal(#manager.sessions.s1.queue, 1)
  equal(calls[2].method, "session/set_config_option"); equal(calls[2].params.value, "openai/gpt-test")
  pending_prompt[1](nil, { stopReason = "end_turn" })
  equal(#pending_prompt, 2); equal(manager.sessions.s1.status, "running")
  pending_prompt[2](nil, { stopReason = "end_turn" }); equal(manager.sessions.s1.status, "idle")
  manager:stop()
end)

test("session reuse is isolated by canonical workspace", function()
  local calls, prompts, next_session = {}, {}, 0
  local fake = { state = "disconnected", capabilities = {} }
  function fake:start(cb) self.state = "ready"; cb(); return true end
  function fake:request(method, params, cb)
    calls[#calls + 1] = { method = method, params = params }
    if method == "session/new" then next_session = next_session + 1; cb(nil, { sessionId = "s" .. next_session })
    elseif method == "session/prompt" then prompts[params.sessionId] = cb end
    return true
  end
  function fake:stop() return true end
  local manager = require("acp_nvim.sessions.manager").new(assert(require("acp_nvim.config").resolve({ idle_timeout = 0 })), { client_factory = function() return fake end })
  local a, b = assert(require("acp_nvim.workspace").canonical("/tmp/project-a")), assert(require("acp_nvim.workspace").canonical("/tmp/project-b"))
  manager:enqueue({ instruction = "A1", prompt = "A1", workspace = a }, function() end)
  manager:enqueue({ instruction = "B1", prompt = "B1", workspace = b }, function() end)
  manager:enqueue({ instruction = "A2", prompt = "A2", workspace = a }, function() end)
  equal(manager.reuse[a], "s1"); equal(manager.reuse[b], "s2")
  equal(manager.sessions.s1.cwd, a); equal(manager.sessions.s2.cwd, b); equal(#manager.sessions.s1.queue, 1)
  equal(#manager:entries(a), 1); equal(#manager:entries(b), 1)
  local new_cwds = {}; for _, call in ipairs(calls) do if call.method == "session/new" then new_cwds[#new_cwds + 1] = call.params.cwd end end
  equal(new_cwds, { a, b })
  prompts.s1(nil, {}); prompts.s1(nil, {}); prompts.s2(nil, {}); manager:stop()
end)

test("idle disconnect preserves reuse and resumes the same session", function()
  local clients, calls, next_session = {}, {}, 0
  local function factory(opts)
    local client = { state = "disconnected", capabilities = { sessionCapabilities = { resume = {} } } }
    function client:start(cb) self.state = "ready"; cb(); return true end
    function client:request(method, params, cb)
      calls[#calls + 1] = { method = method, params = params }
      if method == "session/new" then next_session = next_session + 1; cb(nil, { sessionId = "same" })
      elseif method == "session/resume" then cb(nil, {})
      elseif method == "session/prompt" then cb(nil, {}) end
      return true
    end
    function client:stop() self.state = "disconnected"; opts.on_state("disconnected"); return true end
    clients[#clients + 1] = client; return client
  end
  local config = assert(require("acp_nvim.config").resolve({ idle_timeout = 10 }))
  local manager = require("acp_nvim.sessions.manager").new(config, { cwd = "/tmp/resume-project", client_factory = factory })
  local workspace = manager.process_cwd
  manager:enqueue({ instruction = "first", prompt = "first", workspace = workspace }, function(err) equal(err, nil) end)
  wait_for(function() return manager.client == nil end, "idle connection remained open")
  equal(manager.reuse[workspace], "same"); equal(manager.sessions.same.connection_state, "detached")
  local accepted
  manager:enqueue({ instruction = "second", prompt = "second", workspace = workspace }, function(err, id) equal(err, nil); accepted = id end)
  equal(accepted, "same"); equal(next_session, 1); equal(#clients, 2)
  local resume
  for _, call in ipairs(calls) do if call.method == "session/resume" then resume = call end end
  truthy(resume); equal(resume.params.cwd, workspace)
  manager:stop()
end)

test("detached sessions fall back to load and refuse undocumented continuity", function()
  local generation, calls = 0, {}
  local capabilities = { {}, { loadSession = true }, { loadSession = false, sessionCapabilities = { resume = false } } }
  local function factory()
    generation = generation + 1
    local client = { state = "disconnected", capabilities = capabilities[generation] or {} }
    function client:start(cb) self.state = "ready"; cb(); return true end
    function client:request(method, params, cb)
      calls[#calls + 1] = method
      if method == "session/new" then cb(nil, { sessionId = "loaded" })
      elseif method == "session/load" or method == "session/prompt" then cb(nil, {}) end
      return true
    end
    function client:stop() return true end
    return client
  end
  local manager = require("acp_nvim.sessions.manager").new(assert(require("acp_nvim.config").resolve({ idle_timeout = 0 })), { cwd = "/tmp/load-project", client_factory = factory })
  local workspace = manager.process_cwd
  manager:enqueue({ instruction = "first", prompt = "first", workspace = workspace }, function() end)
  manager:_detach_all(); manager.client = nil
  manager:enqueue({ instruction = "second", prompt = "second", workspace = workspace }, function(err) equal(err, nil) end)
  truthy(vim.tbl_contains(calls, "session/load")); equal(manager.sessions.loaded.connection_state, "attached")
  manager:_detach_all(); manager.client = nil
  local continuity_error
  manager:enqueue({ instruction = "third", prompt = "third", workspace = workspace }, function(err) continuity_error = err end)
  truthy(continuity_error:find("supports neither session/resume nor session/load", 1, true))
  equal(manager.reuse[workspace], "loaded"); manager:stop()
end)

test("disconnecting an in-flight reconnect resolves each waiter once", function()
  local options, resume_callback, callback_count, callback_error
  local client = { state = "disconnected", capabilities = { sessionCapabilities = { resume = {} } } }
  function client:start(cb) self.state = "ready"; cb(); return true end
  function client:request(method, _, cb)
    if method == "session/new" then cb(nil, { sessionId = "interrupted" })
    elseif method == "session/prompt" then cb(nil, {})
    elseif method == "session/resume" then resume_callback = cb end
    return true
  end
  function client:stop() return true end
  local manager = require("acp_nvim.sessions.manager").new(assert(require("acp_nvim.config").resolve({ idle_timeout = 0 })), {
    cwd = "/tmp/interrupted-project",
    client_factory = function(opts) options = opts; return client end,
  })
  local workspace = manager.process_cwd
  manager:enqueue({ instruction = "first", prompt = "first", workspace = workspace }, function() end)
  manager:_detach_all(); manager.client = nil; client.state = "disconnected"
  manager:enqueue({ instruction = "second", prompt = "second", workspace = workspace }, function(err)
    callback_count = (callback_count or 0) + 1; callback_error = err
  end)
  truthy(resume_callback)
  options.on_state("disconnected")
  equal(callback_count, 1); truthy(callback_error:find("became disconnected", 1, true))
  resume_callback({ message = "late transport failure" })
  equal(callback_count, 1)
  manager:stop()
end)

test("disconnecting an initial session load cannot attach it later", function()
  local options, load_callback, attach_count, attach_error
  local client = {
    state = "disconnected",
    capabilities = { loadSession = true, sessionCapabilities = { list = {} } },
  }
  function client:start(cb) self.state = "ready"; cb(); return true end
  function client:request(method, _, cb)
    if method == "session/list" then cb(nil, { sessions = { { sessionId = "history", cwd = "/tmp/load-interrupted" } } })
    elseif method == "session/load" then load_callback = cb end
    return true
  end
  function client:stop() return true end
  local manager = require("acp_nvim.sessions.manager").new(assert(require("acp_nvim.config").resolve({ idle_timeout = 0 })), {
    cwd = "/tmp/load-interrupted",
    client_factory = function(opts) options = opts; return client end,
  })
  manager:discover(function(err) equal(err, nil) end)
  manager:attach("history", function(err)
    attach_count = (attach_count or 0) + 1; attach_error = err
  end)
  truthy(load_callback)
  options.on_state("failed")
  equal(attach_count, 1); truthy(attach_error:find("became failed", 1, true))
  equal(manager.sessions.history, nil)
  load_callback(nil, {})
  equal(attach_count, 1); equal(manager.sessions.history, nil)
  manager:stop()
end)

test("queued session messages can be cancelled without affecting the active turn", function()
  local prompt_callback
  local fake = { state = "disconnected" }
  function fake:start(cb) self.state = "ready"; cb(); return true end
  function fake:request(method, _, cb)
    if method == "session/new" then cb(nil, { sessionId = "s1" }) elseif method == "session/prompt" then prompt_callback = cb end
    return true
  end
  function fake:stop() return true end
  local manager = require("acp_nvim.sessions.manager").new(assert(require("acp_nvim.config").resolve({ idle_timeout = 0 })), { client_factory = function() return fake end })
  manager:enqueue({ instruction = "active", prompt = "active" }, function() end)
  local queued_id
  manager:enqueue({ instruction = "queued", prompt = "queued" }, function(_, _, id) queued_id = id end)
  equal(#manager.sessions.s1.queue, 1); assert(manager:cancel_queued("s1", queued_id)); equal(#manager.sessions.s1.queue, 0)
  prompt_callback(nil, {}); equal(manager.sessions.s1.status, "idle")
  manager:stop()
end)

test("e2e: collect two ranges, stage, send, and open transcript", function()
  require("acp_nvim.commands").register()
  local app = require("acp_nvim")
  app.setup({ idle_timeout = 0 })
  local state = app._state
  local source_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(source_buf, vim.fn.tempname() .. ".lua")
  vim.api.nvim_buf_set_lines(source_buf, 0, -1, false, { "local one = 1", "local two = 2", "return one + two" })
  vim.api.nvim_set_current_buf(source_buf)
  app.add_context(source_buf, 1, 1)
  local Input = require("acp_nvim.ui.input")
  local original_input = Input.open
  Input.open = function(_, callback) callback("keep this return shape") end
  app.add_context_with_instruction(source_buf, 3, 3)
  Input.open = original_input
  equal(#state.store:list(), 2); equal(state.store:list()[2].instruction, "keep this return shape")

  local Transcript = require("acp_nvim.sessions.transcript")
  local transcript = Transcript.new(); transcript:update({ sessionUpdate = "agent_message_chunk", content = { text = "Done" } })
  local fake_manager = { sessions = { s1 = { id = "s1", status = "idle", queue = {}, transcript = transcript } }, order = { "s1" } }
  function fake_manager:enqueue(message, callback) self.message = message; callback(nil, "s1") end
  function fake_manager:stop() end
  function fake_manager:connect(callback) callback() end
  function fake_manager:cancel() return true end
  state.manager = fake_manager

  local context_buf = app.open_context()
  local context_ui = require("acp_nvim.ui.context")
  local initial_view = table.concat(vim.api.nvim_buf_get_lines(context_buf, 0, -1, false), "\n")
  truthy(initial_view:find("x stage/unstage", 1, true)); truthy(initial_view:find("[ ] unstaged and retained", 1, true))
  truthy(initial_view:find("Overall instruction:", 1, true)); truthy(type(vim.fn.maparg("e", "n", false, true).callback) == "function")
  truthy(initial_view:find("--- context preview ---", 1, true)); truthy(not initial_view:find("staged context preview", 1, true))
  vim.fn.maparg("a", "n", false, true).callback()
  for _, item in ipairs(state.store:list()) do truthy(item.staged, "stage-all left a context unstaged") end
  local staged_view = table.concat(vim.api.nvim_buf_get_lines(context_buf, 0, -1, false), "\n")
  truthy(staged_view:find("[x]", 1, true))
  local view_marks = vim.api.nvim_buf_get_extmarks(context_buf, require("acp_nvim.highlights").namespace, 0, -1, { details = true })
  truthy(#view_marks > 0, "context view has no highlights")
  local source_item = state.store:list()[1]
  local source_mark = vim.api.nvim_buf_get_extmark_by_id(source_buf, require("acp_nvim.context.store").namespace, source_item.extmark, { details = true })
  equal(source_mark[3].hl_group, nil)
  truthy(source_mark[3].virt_text[1][1]:find("ACP staged", 1, true))
  local original_overall_input = Input.open
  Input.open = function(opts, callback) equal(opts.prompt, "Overall instruction"); callback("Refactor both values") end
  vim.fn.maparg("s", "n", false, true).callback()
  Input.open = original_overall_input
  wait_for(function() return #state.store:list() == 0 end, "staged contexts were not consumed")
  truthy(fake_manager.message.prompt:find("Refactor both values", 1, true))
  truthy(fake_manager.message.prompt:find("keep this return shape", 1, true))
  equal(state.instruction, "")
  equal(vim.api.nvim_buf_get_name(0), "acp://session/s1")
  truthy(table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find("Done", 1, true))
  vim.api.nvim_buf_delete(source_buf, { force = true }); app._reset()
end)

test("e2e: sending context uses its workspace instead of setup cwd", function()
  local app = require("acp_nvim")
  local original_cwd = vim.fn.getcwd()
  local setup_root, context_root = vim.fn.tempname(), vim.fn.tempname()
  vim.fn.mkdir(setup_root .. "/.git", "p"); vim.fn.mkdir(context_root .. "/.git", "p")
  local source_path = context_root .. "/main.py"
  vim.fn.writefile({ "print('context workspace')" }, source_path)
  vim.fn.chdir(setup_root)
  app.setup({ idle_timeout = 0 })
  local state = app._state
  local source_buf = vim.fn.bufadd(source_path); vim.fn.bufload(source_buf); vim.api.nvim_set_current_buf(source_buf)
  app.add_context(source_buf, 1, 1); state.store:stage_all(true); state.instruction = "Inspect this"

  local Transcript = require("acp_nvim.sessions.transcript")
  local fake_manager = { sessions = { workspace = { id = "workspace", status = "idle", queue = {}, transcript = Transcript.new() } } }
  function fake_manager:enqueue(message, callback) self.message = message; callback(nil, "workspace") end
  function fake_manager:stop() end
  function fake_manager:cancel() return true end
  state.manager = fake_manager

  state.send()
  wait_for(function() return fake_manager.message ~= nil and #state.store:list() == 0 end, "context was not queued and consumed")
  equal(fake_manager.message.workspace, assert(require("acp_nvim.workspace").canonical(context_root)))
  equal(assert(require("acp_nvim.workspace").canonical(fake_manager.message.contexts[1].path)), assert(require("acp_nvim.workspace").canonical(source_path)))

  app._reset(); vim.api.nvim_buf_delete(source_buf, { force = true }); vim.fn.chdir(original_cwd)
  vim.fn.delete(setup_root, "rf"); vim.fn.delete(context_root, "rf")
end)

test("context actions resolve from source preview lines", function()
  local app = require("acp_nvim")
  app.setup({ idle_timeout = 0 })
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. ".lua")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "two" })
  vim.api.nvim_set_current_buf(buf); app.add_context(buf, 1, 2)
  local context_buf = app.open_context(); local preview_line
  for line, id in pairs(app._state.context_line_ids) do if id == 1 and not app._state.context_header_lines[line] then preview_line = line; break end end
  truthy(preview_line, "source preview line was not associated with its context")
  vim.api.nvim_win_set_cursor(0, { preview_line, 0 }); vim.fn.maparg("x", "n", false, true).callback()
  equal(app._state.store:get(1).staged, true)
  vim.api.nvim_buf_delete(context_buf, { force = true }); vim.api.nvim_buf_delete(buf, { force = true }); app._reset()
end)

test("notification permission policy waits for an explicit session action", function()
  local app = require("acp_nvim")
  app.setup({ idle_timeout = 0, permission_presentation = "notify" })
  local state, selected, replied = app._state, 0, nil
  local original_notify, original_select = vim.notify, vim.ui.select
  vim.notify = function() end
  vim.ui.select = function(options, _, callback) selected = selected + 1; callback(options[1]) end
  state.manager.on_permission({ sessionId = "permission-session", options = { { optionId = "once", name = "Allow once" } } }, function(value) replied = value end)
  equal(selected, 0); truthy(state.permissions["permission-session"])
  state.present_permission("permission-session")
  equal(selected, 1); equal(replied.outcome.optionId, "once")
  vim.notify, vim.ui.select = original_notify, original_select
  app._reset()
end)

test("setup reload handles an existing named context buffer and replaces mappings", function()
  local app = require("acp_nvim")
  app.setup({ idle_timeout = 0, mappings = { open_context = "<leader>ao" } })
  local old = app.open_context()
  app.setup({ idle_timeout = 0, mappings = { open_context = false } })
  local current = app.open_context()
  truthy(vim.api.nvim_buf_is_valid(current)); truthy(current ~= old)
  equal(vim.fn.maparg("<leader>ao", "n"), "")
  truthy(#vim.api.nvim_get_autocmds({ group = "acp_nvim", event = "VimLeavePre" }) == 1)
  app._reset()
end)

test("first-use visual mappings capture the live selection", function()
  local app = require("acp_nvim")
  app.setup({ idle_timeout = 0, mappings = { add_context = "gA", add_context_with_instruction = "gI" } })
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. ".lua")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "two", "three" })
  vim.api.nvim_set_current_buf(buf)
  vim.cmd("normal! ggVj")
  vim.fn.maparg("gA", "x", false, true).callback()
  local first = app._state.store:snapshot(app._state.store:list()[1])
  equal({ first.start_line, first.end_line, first.text }, { 1, 2, "one\ntwo" })

  local Input = require("acp_nvim.ui.input")
  local original_input = Input.open
  Input.open = function(_, callback) callback("third-line note") end
  vim.cmd("normal! G0V")
  vim.fn.maparg("gI", "x", false, true).callback()
  Input.open = original_input
  local second = app._state.store:snapshot(app._state.store:list()[2])
  equal({ second.start_line, second.end_line, second.instruction }, { 3, 3, "third-line note" })
  vim.api.nvim_buf_delete(buf, { force = true }); app._reset()
end)

test("source-buffer removal mapping deletes intersecting context", function()
  local app = require("acp_nvim")
  app.setup({ idle_timeout = 0, mappings = { remove_context = "gD" } })
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. ".lua")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "two", "three" })
  vim.api.nvim_set_current_buf(buf); app.add_context(buf, 1, 2)
  vim.api.nvim_win_set_cursor(0, { 2, 0 }); vim.fn.maparg("gD", "n", false, true).callback()
  equal(#app._state.store:list(), 0)
  vim.api.nvim_buf_delete(buf, { force = true }); app._reset()
end)

test("session discovery is capability-gated, paginated, and load replays transcript", function()
  local callbacks, list_calls = nil, 0
  local fake = { state = "disconnected", capabilities = { loadSession = true, sessionCapabilities = { list = {} } } }
  function fake:start(cb) self.state = "ready"; cb(); return true end
  function fake:request(method, params, cb)
    if method == "session/list" then
      list_calls = list_calls + 1
      if not params.cursor then cb(nil, { sessions = { { sessionId = "old", cwd = "/tmp", title = "Earlier" } }, nextCursor = "next" })
      else cb(nil, { sessions = { { sessionId = "older", cwd = "/tmp" } } }) end
    elseif method == "session/load" then
      callbacks.on_update({ sessionId = params.sessionId, update = { sessionUpdate = "user_message_chunk", messageId = "u1", content = { text = "history" } } })
      cb(nil, {})
    end
    return true
  end
  function fake:stop() self.state = "disconnected"; return true end
  local config = assert(require("acp_nvim.config").resolve({ idle_timeout = 0 }))
  local manager = require("acp_nvim.sessions.manager").new(config, { cwd = "/tmp", client_factory = function(opts) callbacks = opts; return fake end })
  local discovered
  manager:discover(function(err, result) equal(err, nil); discovered = result end)
  equal(list_calls, 2); truthy(discovered.old); truthy(discovered.older)
  local loaded
  manager:attach("old", function(err, session) equal(err, nil); loaded = session end)
  equal(loaded.status, "idle"); equal(loaded.transcript.events[1].text, "history")
  manager:stop()
end)

test("false session discovery capability is unsupported and still idles", function()
  local stopped = false
  local fake = { state = "disconnected", capabilities = { sessionCapabilities = { list = false } } }
  function fake:start(cb) self.state = "ready"; cb(); return true end
  function fake:stop() stopped = true; self.state = "disconnected"; return true end
  local config = assert(require("acp_nvim.config").resolve({ idle_timeout = 10 }))
  local manager = require("acp_nvim.sessions.manager").new(config, { client_factory = function() return fake end })
  manager:discover(function(err, sessions) equal(err, nil); equal(sessions, {}) end)
  wait_for(function() return stopped end, "idle connection did not stop")
  equal(manager.client, nil)
end)

io.stdout:write(("1..%d\n"):format(count))
if failures > 0 then vim.cmd("cquit " .. failures) end

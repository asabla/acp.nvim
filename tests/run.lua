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

local function fake_snacks()
  local function dimension(value, total)
    value = type(value) == "function" and value() or value
    if value and value > 0 and value < 1 then return math.max(1, math.floor(total * value)) end
    return math.max(1, math.floor(value or total))
  end
  local function new_window(opts)
    local view = { opts = opts, buf = opts.buf, closed = false }
    function view:show()
      if self.win and vim.api.nvim_win_is_valid(self.win) then return self end
      self.buf = self.buf or vim.api.nvim_create_buf(false, true)
      local width = math.min(dimension(self.opts.width, vim.o.columns - 4), math.max(1, vim.o.columns - 4))
      local height = math.min(dimension(self.opts.height, vim.o.lines - 4), math.max(1, vim.o.lines - 4))
      self.win = vim.api.nvim_open_win(self.buf, self.opts.enter == true, {
        relative = "editor",
        row = math.max(0, math.floor((vim.o.lines - height - 2) / 2)),
        col = math.max(0, math.floor((vim.o.columns - width) / 2)),
        width = width,
        height = height,
        style = "minimal",
        border = self.opts.border or "none",
      })
      if self.opts.on_win then self.opts.on_win(self) end
      return self
    end
    function view:update()
      if not self.win or not vim.api.nvim_win_is_valid(self.win) then return end
      local config = vim.api.nvim_win_get_config(self.win)
      config.width = math.min(dimension(self.opts.width, vim.o.columns - 4), math.max(1, vim.o.columns - 4))
      config.height = math.min(dimension(self.opts.height, vim.o.lines - 4), math.max(1, vim.o.lines - 4))
      vim.api.nvim_win_set_config(self.win, config)
    end
    function view:focus() if self.win and vim.api.nvim_win_is_valid(self.win) then vim.api.nvim_set_current_win(self.win) end end
    function view:valid() return self.win and vim.api.nvim_win_is_valid(self.win) end
    function view:close()
      if self.closed then return end
      self.closed = true
      if self.win and vim.api.nvim_win_is_valid(self.win) then vim.api.nvim_win_close(self.win, true) end
      if self.opts.on_close then self.opts.on_close(self) end
    end
    if opts.show ~= false then view:show() end
    return view
  end
  local win = setmetatable({}, { __call = function(_, opts) return new_window(opts) end })
  local layout = {}
  function layout.new(opts)
    local value = { opts = opts, wins = opts.wins, closed = false }
    function value:show() for _, view in pairs(self.wins) do view:show() end; return self end
    function value:close()
      if self.closed then return end
      self.closed = true
      for _, view in pairs(self.wins) do view:close() end
      if self.opts.on_close then self.opts.on_close(self) end
    end
    function value:valid() return not self.closed end
    value:show()
    return value
  end
  local picker = {}
  function picker.pick(opts)
    local value = { opts = opts, closed = false, finds = 0 }
    function value:find() self.finds = self.finds + 1 end
    function value:close()
      if self.closed then return end
      self.closed = true
      if self.opts.on_close then self.opts.on_close(self) end
    end
    return value
  end
  return { win = win, layout = layout, picker = picker }
end

local snacks_fixture = fake_snacks()
package.loaded["snacks"] = snacks_fixture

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
  equal(config.ui, {
    context = { width = 0.9, height = 0.85, list_width = 0.35, instruction_height = 0.28 },
    transcript = { position = "right", width = 0.45, height = 0.8 },
    sessions = { width = 0.9, height = 0.8 },
  })
  local invalid, err = Config.resolve({ harness = "missing" })
  equal(invalid, nil); truthy(err:find("unknown harness", 1, true))
  invalid, err = Config.resolve({ permission_presentation = "hidden" })
  equal(invalid, nil); truthy(err:find("permission_presentation", 1, true))
  invalid, err = Config.resolve({ input = { width = 0 } })
  equal(invalid, nil); truthy(err:find("input.width", 1, true))
  invalid, err = Config.resolve({ ui = { context = { list_width = 1 } } })
  equal(invalid, nil); truthy(err:find("ui.context.list_width", 1, true))
  invalid, err = Config.resolve({ ui = { transcript = { position = "middle" } } })
  equal(invalid, nil); truthy(err:find("ui.transcript.position", 1, true))
end)

test("harness identifiers resolve to installed ACP executables", function()
  local Harnesses = require("acp_nvim.harnesses")
  equal(assert(Harnesses.get("opencode")).command, { "opencode", "acp" })
  equal(assert(Harnesses.get("codex")).command, { "codex-acp" })
  local unsupported, err = Harnesses.get("claudecode")
  equal(unsupported, nil); truthy(err:find("unknown harness", 1, true))
end)

test("command overrides reject invalid argv and keep built-in defaults isolated", function()
  local Config = require("acp_nvim.config")
  for _, invalid in ipairs({ "agent acp", {}, { " " }, { "agent", false }, { "agent", "a\0b" },
    { [1] = "agent", [3] = "acp" }, { executable = "agent" } }) do
    local config, err = Config.resolve({ command = invalid })
    equal(config, nil); truthy(err:find("command", 1, true))
  end
  local command = { "/some path/wrapper", "opencode", "acp" }
  local config = assert(Config.resolve({ command = command }))
  command[1] = "changed"
  equal(config.command[1], "/some path/wrapper")
  equal(assert(require("acp_nvim.harnesses").get("opencode")).command, { "opencode", "acp" })
end)

test("command override starts lazily and health checks only its executable", function()
  local command = { vim.v.progpath, "--clean", "--headless", "-l", root .. "/tests/fixtures/fake_acp.lua", "literal arg" }
  local app = require("acp_nvim").setup({ harness = "codex", command = command, idle_timeout = 0 })
  local manager = app._state.manager
  equal(manager.client, nil)
  local original, messages = vim.health, {}
  local function record(message) messages[#messages + 1] = message end
  vim.health = { start = record, info = record, ok = record, error = record }
  require("acp_nvim.health").check()
  vim.health = original
  local report = table.concat(messages, "\n")
  truthy(report:find(vim.v.progpath, 1, true)); equal(report:find("literal arg", 1, true), nil)
  manager.client_factory = function(opts)
    equal(opts.command, command)
    return require("acp_nvim.protocol.client").new(opts)
  end
  local started
  manager:connect(function(err) started = err or true end)
  wait_for(function() return started ~= nil end)
  local client = manager.client
  equal(started, true); equal(client.info.name, "fake-acp")
  app._reset()
  wait_for(function() return client.state == "disconnected" end)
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

test("deleted ranges cannot drift onto adjacent lines or be revived by staging", function()
  local store = require("acp_nvim.context.store").new()
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(buf, vim.fn.tempname())
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "before", "selected", "after" })
  local removed = assert(store:add(buf, 2, 2))
  local kept = assert(store:add(buf, 3, 3))
  vim.api.nvim_buf_set_lines(buf, 1, 2, false, {})
  store:stage_all(true)
  local frozen, err = store:freeze_staged()
  equal(frozen, nil); truthy(err:find("stale context", 1, true))
  equal(store:snapshot(removed), nil)
  assert(store:stage(removed.id, false))
  vim.api.nvim_buf_set_text(buf, 1, 0, 1, 5, { "updated" })
  frozen = assert(store:freeze_staged())
  equal(#frozen, 1); equal(frozen[1].id, kept.id); equal(frozen[1].text, "updated")
  vim.api.nvim_buf_delete(buf, { force = true })
end)

test("named scratch buffers cannot become source context", function()
  local store = require("acp_nvim.context.store").new()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, "acp://test-preview")
  local item, err = store:add(buf, 1, 1)
  equal(item, nil); equal(err, "context requires a file-backed buffer")
  vim.api.nvim_buf_delete(buf, { force = true })
end)

test("missing source marks, renamed files and unloaded buffers fail closed", function()
  local Store = require("acp_nvim.context.store")
  local store = Store.new()
  local path = vim.fn.tempname()
  vim.fn.writefile({ "selected" }, path)
  local buf = vim.fn.bufadd(path); vim.fn.bufload(buf)
  local item = assert(store:add(buf, 1, 1))
  vim.api.nvim_buf_set_name(buf, path .. ".renamed")
  equal(store:snapshot(item), nil)
  vim.api.nvim_buf_set_name(buf, path)
  vim.api.nvim_buf_delete(buf, { unload = true })
  store:stage_all(true)
  equal(store:freeze_staged(), nil)
  vim.fn.bufload(buf)
  equal(store:snapshot(item), nil)
  local fresh = assert(store:add(buf, 1, 1))
  equal(store:snapshot(item), nil)
  assert(store:remove(item.id))
  equal(store:snapshot(fresh).text, "selected")
  vim.api.nvim_buf_del_extmark(buf, Store.namespace, fresh.extmark)
  store:stage_all(true)
  equal(store:freeze_staged(), nil)
  vim.api.nvim_buf_delete(buf, { force = true }); vim.uv.fs_unlink(path)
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

test("frozen diagnostics intersect the entire staged range and respect exclusive ends", function()
  local store = require("acp_nvim.context.store").new()
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(buf, vim.fn.tempname())
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "before", "one", "two", "three", "after" })
  assert(store:add(buf, 2, 4)); assert(store:add(buf, 5, 5)); store:stage_all(true)
  local ns = vim.api.nvim_create_namespace("acp-test-diagnostics")
  vim.diagnostic.set(ns, buf, {
    { lnum = 0, col = 0, end_lnum = 1, end_col = 0, message = "ends before" },
    { lnum = 0, col = 1, end_lnum = 1, end_col = 1, message = "overlaps" },
    { lnum = 1, col = 0, message = "first" },
    { lnum = 2, col = 0, message = "middle" },
    { lnum = 3, col = 0, end_lnum = 4, end_col = 1, message = "spans both" },
    { lnum = 4, col = 0, message = "after" },
  })
  local frozen = assert(store:freeze_staged())
  vim.diagnostic.reset(ns, buf)
  vim.api.nvim_buf_delete(buf, { force = true })
  equal(frozen[1].diagnostics, { "overlaps", "first", "middle", "spans both" })
  equal(frozen[2].diagnostics, { "spans both", "after" })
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

test("session metadata follows model selection, live configuration and token usage", function()
  local function options(model)
    return { configOptions = { { id = "backend", category = "model", currentValue = model } } }
  end
  local fake, prompt, manager = {}, nil, nil
  function fake:start(cb) self.state = "ready"; cb(); return true end
  function fake:request(method, _, cb)
    if method == "session/new" then
      local result = options("initial"); result.sessionId = "meta"; cb(nil, result)
    elseif method == "session/set_config_option" then
      manager:_update({ sessionId = "meta", update = { sessionUpdate = "usage_update", used = 1, size = 8000 } })
      cb(nil, options("confirmed"))
    elseif method == "session/prompt" then prompt = cb end
  end
  function fake:stop() self.state = "disconnected" end
  local app = require("acp_nvim").setup({ idle_timeout = 0, model = "requested" })
  local state = app._state
  manager = state.manager
  manager.client_factory = function() return fake end
  local message = { instruction = "hello", prompt = "hello" }
  manager:enqueue(message, function(err) equal(err, nil) end)
  local view = require("acp_nvim.ui.session")
  local buf = assert(view.open(state, "meta"))
  local function text() return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n") end
  truthy(text():find("# Model: confirmed", 1, true))
  truthy(text():find("# Context: 1 / 8000 tokens", 1, true))
  equal(text():find("# Tokens:", 1, true), nil)
  local function update(value) manager:_update({ sessionId = "meta", update = value }) end
  update({ sessionUpdate = "usage_update", used = 0, size = 8000 })
  wait_for(function() return text():find("# Context: 0 / 8000 tokens", 1, true) end)
  update({ sessionUpdate = "usage_update", used = 125, size = 8000 })
  update({ sessionUpdate = "usage_update", used = "bad", size = -1 })
  update({ sessionUpdate = "config_option_update", configOptions = options("live").configOptions })
  prompt(nil, { stopReason = "end_turn", usage = { inputTokens = 20, outputTokens = 10, totalTokens = 35 } })
  wait_for(function() return text():find("# Tokens: 20 input, 10 output, 35 total", 1, true) end)
  truthy(text():find("# Model: live", 1, true)); truthy(text():find("# Context: 125 / 8000 tokens", 1, true))
  equal(text():find("## Status", 1, true), nil); equal(text():find("confirmed", 1, true), nil)
  update({ sessionUpdate = "config_option_update", configOptions = {} })
  manager:enqueue(message, function(err) equal(err, nil) end)
  prompt(nil, { stopReason = "end_turn" })
  wait_for(function() return not text():find("# Model:", 1, true) and not text():find("# Tokens:", 1, true) end)
  app._reset()
end)

test("loaded sessions expose reported model and replayed context usage without status noise", function()
  local fake = { capabilities = { loadSession = true } }
  local manager
  function fake:start(cb) self.state = "ready"; cb(); return true end
  function fake:request(method, _, cb)
    equal(method, "session/load")
    manager:_update({ sessionId = "old", update = { sessionUpdate = "usage_update", used = 50, size = 100 } })
    cb(nil, { configOptions = { { id = "model", currentValue = "provider/model" } } })
  end
  function fake:stop() self.state = "disconnected" end
  manager = require("acp_nvim.sessions.manager").new(assert(require("acp_nvim.config").resolve({ idle_timeout = 0 })),
    { client_factory = function() return fake end })
  manager.discovered.old = { cwd = manager.process_cwd }
  manager:attach("old", function(err) equal(err, nil) end)
  local lines = require("acp_nvim.ui.session").lines({ manager = manager }, "old")
  truthy(vim.tbl_contains(lines, "# Model: provider/model"))
  truthy(vim.tbl_contains(lines, "# Context: 50 / 100 tokens"))
  equal(#manager.sessions.old.transcript.events, 0)
  manager:stop()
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

test("session picker formats titles and statuses", function()
  local Transcript = require("acp_nvim.sessions.transcript")
  local sessions = {}
  local entries = {
    { id = "running-session", status = "running" }, { id = "idle-session", status = "idle" },
    { id = "available-session", status = "available", title = "History", info = { cwd = "/tmp/project" } },
  }
  local state = {
    config = assert(require("acp_nvim.config").resolve({})),
    session_bufs = {}, session_views = {}, permissions = {}, present_permission = function() end,
    manager = {
      sessions = sessions,
      discovery = { ["/tmp/project"] = { status = "ready" } },
      entries = function() return entries end,
      discover = function(_, _, callback) callback(nil, entries) end,
      attach = function(_, id, callback)
        sessions[id] = { id = id, cwd = entries[3].info.cwd, status = "idle", queue = {}, transcript = Transcript.new() }
        sessions[id].transcript:update({ sessionUpdate = "agent_message_chunk", content = { text = "Restored" } })
        callback(nil, sessions[id])
      end,
      cancel = function() return true end,
      cancel_queued = function() return true end,
    },
  }
  local picker = assert(require("acp_nvim.ui.dashboard").open(state, "/tmp/project"))
  equal(#picker.opts.items, 3)
  local running = picker.opts.format(picker.opts.items[1])
  equal(running[1][2], "AcpNvimActive")
  local available = picker.opts.format(picker.opts.items[3])
  equal(available[1][2], "AcpNvimUnstaged"); equal(available[3][1], "  History"); equal(available[4][1], "  /tmp/project")
  local preview = { lines = nil }
  function preview:set_title() end
  function preview:set_lines(lines) self.lines = lines end
  local preview_buf = vim.api.nvim_create_buf(false, true)
  picker.opts.preview({ preview = preview, item = picker.opts.items[3], buf = preview_buf })
  truthy(table.concat(preview.lines, "\n"):find("History", 1, true))
  picker.opts.confirm(picker, picker.opts.items[3])
  wait_for(function() return state.session_views["available-session"] ~= nil end, "historical session did not open")
  truthy(table.concat(vim.api.nvim_buf_get_lines(state.session_bufs["available-session"], 0, -1, false), "\n"):find("Restored", 1, true))
  state.session_views["available-session"]:close()
  vim.api.nvim_buf_delete(preview_buf, { force = true })
end)

test("session picker formats its discovery placeholder", function()
  local state = {
    config = assert(require("acp_nvim.config").resolve({})),
    manager = {
      sessions = {},
      discovery = { ["/tmp/project"] = { status = "ready" } },
      entries = function() return {} end,
      discover = function(_, _, callback) callback(nil, {}) end,
    },
  }
  local picker = assert(require("acp_nvim.ui.dashboard").open(state, "/tmp/project"))
  equal(#picker.opts.items, 1)
  local formatted = picker.opts.format(picker.opts.items[1])
  equal(formatted[4][1], "")
  picker:close()
end)

test("session target picker filters by workspace and returns the selected id", function()
  local workspace = assert(require("acp_nvim.workspace").canonical("/tmp/project"))
  local entries = {
    { id = "matching", status = "available", title = "Matching", info = { cwd = workspace } },
    { id = "other", status = "available", title = "Other", info = { cwd = "/tmp/other" } },
  }
  local state = {
    config = assert(require("acp_nvim.config").resolve({})),
    manager = {
      sessions = {},
      discovery = { [workspace] = { status = "ready" } },
      entries = function() return entries end,
      discover = function(_, _, callback) callback(nil, entries) end,
    },
  }
  local selected
  local picker = assert(require("acp_nvim.ui.dashboard").select(state, workspace, function(id) selected = id end))
  equal(#picker.opts.items, 1); equal(picker.opts.items[1].id, "matching")
  local preview = { lines = nil }
  function preview:set_title() end
  function preview:set_lines(lines) self.lines = lines end
  local preview_buf = vim.api.nvim_create_buf(false, true)
  picker.opts.preview({ preview = preview, item = picker.opts.items[1], buf = preview_buf })
  truthy(table.concat(preview.lines, "\n"):find("send the staged message", 1, true))
  picker.opts.confirm(picker, picker.opts.items[1])
  equal(selected, "matching"); equal(picker.closed, true)
  vim.api.nvim_buf_delete(preview_buf, { force = true })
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

test("Snacks dependency failures are actionable", function()
  package.loaded["snacks"] = nil
  local snacks, err = require("acp_nvim.ui.snacks").get()
  package.loaded["snacks"] = snacks_fixture
  equal(snacks, nil); truthy(err:find("folke/snacks.nvim", 1, true))
end)

test("health reports a missing Snacks presentation dependency", function()
  package.loaded["snacks"] = nil
  local app = require("acp_nvim")
  local original_state, original_health = app._state, vim.health
  local messages = { ok = {}, error = {} }
  vim.health = {
    start = function() end,
    info = function() end,
    ok = function(message) messages.ok[#messages.ok + 1] = message end,
    error = function(message) messages.error[#messages.error + 1] = message end,
  }
  app._state = { config = assert(require("acp_nvim.config").resolve({})) }
  require("acp_nvim.health").check()
  app._state, vim.health = original_state, original_health
  package.loaded["snacks"] = snacks_fixture
  local reported = false
  for _, message in ipairs(messages.error) do if message:find("folke/snacks.nvim", 1, true) then reported = true end end
  truthy(reported, "health omitted the missing Snacks dependency")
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

test("live session diffs refresh buffers only after disk matches, never during replay", function()
  local app = require("acp_nvim")
  app.setup({ idle_timeout = 0 })
  local manager = app._state.manager
  local transcript = require("acp_nvim.sessions.transcript").new()
  manager.sessions.live = { transcript = transcript }
  local path = vim.fn.tempname()
  vim.fn.writefile({ "old" }, path)
  local buf = vim.fn.bufadd(path); vim.fn.bufload(buf)
  local diff = { type = "diff", path = path, oldText = "old", newText = "new" }
  local params = { sessionId = "live", update = { sessionUpdate = "tool_call_update", toolCallId = "edit", content = { diff } } }
  manager:_update(params)
  equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "old" })
  vim.fn.writefile({ "new" }, path)
  transcript:begin_replay(); manager:_update(params); transcript:end_replay()
  equal(transcript.diffs[path], diff)
  equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "old" })
  manager:_update(params)
  equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "new" })
  equal(vim.bo[buf].modified, false)
  vim.api.nvim_buf_delete(buf, { force = true }); vim.uv.fs_unlink(path); app._reset()
end)

test("delayed reloads preserve later buffer and disk edits", function()
  local path = vim.fn.tempname()
  vim.fn.writefile({ "old" }, path)
  local buf = vim.fn.bufadd(path); vim.fn.bufload(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "mine" })
  vim.fn.writefile({ "new" }, path)
  local original_select, choices = vim.ui.select, {}
  vim.ui.select = function(_, _, callback) choices[#choices + 1] = callback end
  local reconcile = require("acp_nvim.buffers.reconcile").reconcile
  local diff, seen = { path = path, oldText = "old", newText = "new" }, {}
  reconcile(diff, seen); reconcile(diff, seen)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "later" })
  choices[1]("Reload from disk")
  reconcile(diff, seen)
  vim.ui.select = original_select
  equal(#choices, 2)
  vim.fn.writefile({ "even newer" }, path)
  choices[2]("Reload from disk")
  equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "later" })
  equal(vim.bo[buf].modified, true)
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

test("typing during an asynchronous merge preserves the latest edit", function()
  if vim.fn.executable("git") ~= 1 then return end
  local path = vim.fn.tempname()
  vim.fn.writefile({ "one", "middle", "three" }, path)
  local buf = vim.fn.bufadd(path); vim.fn.bufload(buf)
  vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "ONE" })
  vim.fn.writefile({ "one", "middle", "THREE" }, path)
  local original_select, original_notify, notice = vim.ui.select, vim.notify, nil
  vim.ui.select = function(_, _, callback) callback("Merge changes") end
  vim.notify = function(message) notice = message end
  require("acp_nvim.buffers.reconcile").reconcile({ path = path, oldText = "one\nmiddle\nthree", newText = "one\nmiddle\nTHREE" })
  vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "latest" })
  local finished = vim.wait(3000, function() return notice ~= nil end)
  vim.ui.select, vim.notify = original_select, original_notify
  truthy(finished)
  equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "latest", "middle", "three" })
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

test("overlapping sends share creation and model setup in FIFO order only under reuse", function()
  local creates, models, prompts, accepted = {}, {}, {}, {}
  local fake = {}
  function fake:start(cb) self.state = "ready"; cb(); return true end
  function fake:request(method, _, cb)
    if method == "session/new" then creates[#creates + 1] = cb
    elseif method == "session/set_config_option" then models[#models + 1] = cb
    elseif method == "session/prompt" then prompts[#prompts + 1] = cb end
  end
  function fake:stop() self.state = "disconnected" end
  local config = assert(require("acp_nvim.config").resolve({ model = "chosen", idle_timeout = 0 }))
  local manager = require("acp_nvim.sessions.manager").new(config, { client_factory = function() return fake end })
  local function send(text, cwd)
    manager:enqueue({ instruction = text, prompt = text, workspace = cwd }, function(err, id)
      accepted[#accepted + 1] = { text, err or id }
    end)
  end
  send("one"); send("two", manager.process_cwd .. "/"); send("other", "/tmp")
  equal(#creates, 2)
  creates[1](nil, { sessionId = "shared", configOptions = { { id = "model" } } })
  send("three")
  equal(#creates, 2); equal(#models, 1); equal(#prompts, 0)
  models[1](nil, {})
  equal(accepted, { { "one", "shared" }, { "two", "shared" }, { "three", "shared" } })
  for index, text in ipairs({ "one", "two", "three" }) do
    equal(#prompts, index); equal(manager.sessions.shared.active.prompt, text); prompts[index](nil, {})
  end
  send("other2", "/tmp")
  creates[2]({ message = "unavailable" })
  equal(accepted[4], { "other", "unavailable" }); equal(accepted[5], { "other2", "unavailable" })
  send("retry", "/tmp"); equal(#creates, 3)
  manager:stop()
  equal(accepted[6][1], "retry"); truthy(accepted[6][2]:find("closed"))
  creates[3](nil, { sessionId = "late" })
  equal(#accepted, 6); equal(manager.sessions.late, nil)

  config.session_policy = "new"
  send("fresh1"); send("fresh2"); equal(#creates, 5)
  creates[4]({ message = "first" }); creates[5]({ message = "second" })
  equal(accepted[7][2], "first"); equal(accepted[8][2], "second")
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

test("explicit enqueue targets a running session and adopts it for reuse", function()
  local changed, prompt_calls = 0, 0
  local fake = { state = "disconnected", capabilities = {} }
  function fake:start(cb) self.state = "ready"; cb(); return true end
  function fake:request(method)
    if method == "session/prompt" then prompt_calls = prompt_calls + 1 end
    return true
  end
  function fake:stop() self.state = "disconnected"; return true end
  local manager = require("acp_nvim.sessions.manager").new(assert(require("acp_nvim.config").resolve({ idle_timeout = 0 })), {
    cwd = "/tmp",
    client_factory = function() return fake end,
    on_change = function() changed = changed + 1 end,
  })
  local workspace = manager.process_cwd
  manager.sessions.target = {
    id = "target", cwd = workspace, status = "running", connection_state = "attached",
    queue = {}, transcript = require("acp_nvim.sessions.transcript").new(),
  }
  manager.order = { "target" }
  local accepted
  manager:enqueue_to("target", { instruction = "follow up", prompt = "follow up", workspace = workspace }, function(err, session_id, message_id)
    equal(err, nil); accepted = { session_id, message_id }
  end)
  equal(accepted, { "target", 1 }); equal(#manager.sessions.target.queue, 1)
  equal(prompt_calls, 0); equal(manager.reuse[workspace], "target"); truthy(changed > 0)
  local mismatch
  manager:enqueue_to("target", { instruction = "wrong", prompt = "wrong", workspace = "/other" }, function(err) mismatch = err end)
  truthy(mismatch:find(("cannot send context for /other to session target in %s"):format(workspace), 1, true))
  equal(#manager.sessions.target.queue, 1)
  manager:stop()
end)

test("explicit enqueue loads a discovered session before prompting it", function()
  local calls, prompt_callback = {}, nil
  local fake = { state = "disconnected", capabilities = { loadSession = true } }
  function fake:start(cb) self.state = "ready"; cb(); return true end
  function fake:request(method, params, cb)
    calls[#calls + 1] = { method = method, params = vim.deepcopy(params) }
    if method == "session/load" then cb(nil, {})
    elseif method == "session/prompt" then prompt_callback = cb end
    return true
  end
  function fake:stop() self.state = "disconnected"; return true end
  local manager = require("acp_nvim.sessions.manager").new(assert(require("acp_nvim.config").resolve({ idle_timeout = 0 })), {
    cwd = "/tmp", client_factory = function() return fake end,
  })
  local workspace = manager.process_cwd
  manager.discovered.history = { sessionId = "history", cwd = workspace, title = "Earlier" }
  local accepted
  manager:enqueue_to("history", { instruction = "continue", prompt = "continue", workspace = workspace }, function(err, session_id)
    equal(err, nil); accepted = session_id
  end)
  equal(accepted, "history"); equal(calls[1].method, "session/load"); equal(calls[1].params.cwd, workspace)
  equal(calls[2].method, "session/prompt"); equal(calls[2].params.sessionId, "history")
  equal(manager.sessions.history.status, "running"); equal(manager.reuse[workspace], "history")
  prompt_callback(nil, {}); manager:stop()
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
  local initial_view = table.concat(vim.api.nvim_buf_get_lines(context_buf, 0, -1, false), "\n")
  truthy(initial_view:find("x toggle", 1, true)); truthy(initial_view:find("[ ]", 1, true))
  truthy(type(vim.fn.maparg("e", "n", false, true).callback) == "function")
  local preview = table.concat(vim.api.nvim_buf_get_lines(state.context_preview_buf, 0, -1, false), "\n")
  truthy(preview:find("local one", 1, true))
  equal(vim.api.nvim_buf_get_lines(state.context_instruction_buf, 0, -1, false), { "" })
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
  vim.api.nvim_set_current_win(state.context_windows.instruction.win)
  vim.api.nvim_buf_set_lines(state.context_instruction_buf, 0, -1, false, { "Refactor both values" })
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = state.context_instruction_buf })
  vim.fn.maparg("<C-s>", "n", false, true).callback()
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

test("e2e: choose a workspace session without consuming context on picker cancellation", function()
  local app = require("acp_nvim")
  app.setup({ idle_timeout = 0 })
  local state = app._state
  local source_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(source_buf, vim.fn.tempname() .. ".lua")
  vim.api.nvim_buf_set_lines(source_buf, 0, -1, false, { "return 'continue here'" })
  vim.api.nvim_set_current_buf(source_buf)
  app.add_context(source_buf, 1, 1); state.store:stage_all(true); state.instruction = "Continue in the selected session"
  local workspace = assert(require("acp_nvim.workspace").resolve({ vim.api.nvim_buf_get_name(source_buf) }, vim.fn.getcwd()))

  local Transcript = require("acp_nvim.sessions.transcript")
  local entries = {
    { id = "target", status = "available", title = "Target", info = { cwd = workspace } },
    { id = "other", status = "available", title = "Other", info = { cwd = "/tmp/other" } },
  }
  local fake_manager = { sessions = {}, discovery = { [workspace] = { status = "ready" } } }
  function fake_manager:entries() return entries end
  function fake_manager:discover(_, callback) callback(nil, entries) end
  function fake_manager:enqueue_to(id, message, callback)
    self.target, self.message = id, message
    local transcript = Transcript.new()
    transcript:update({ sessionUpdate = "agent_message_chunk", content = { text = "Continued" } })
    self.sessions[id] = { id = id, cwd = workspace, status = "idle", queue = {}, transcript = transcript }
    callback(nil, id, 1)
  end
  function fake_manager:stop() end
  function fake_manager:cancel() return true end
  function fake_manager:cancel_queued() return true end
  state.manager = fake_manager

  local context_buf = app.open_context()
  truthy(table.concat(vim.api.nvim_buf_get_lines(context_buf, 0, -1, false), "\n"):find("S choose session", 1, true))
  local instruction_mapping = vim.api.nvim_buf_call(state.context_instruction_buf, function()
    return vim.fn.maparg("S", "n", false, true).callback
  end)
  truthy(type(instruction_mapping) == "function")
  vim.fn.maparg("S", "n", false, true).callback()
  local cancelled_picker = state.session_picker
  equal(#cancelled_picker.opts.items, 1); equal(cancelled_picker.opts.items[1].id, "target")
  cancelled_picker:close()
  equal(#state.store:list(), 1); equal(state.instruction, "Continue in the selected session")

  vim.fn.maparg("S", "n", false, true).callback()
  local picker = state.session_picker
  state.instruction = "Changed after the picker opened"
  picker.opts.confirm(picker, picker.opts.items[1])
  wait_for(function() return fake_manager.message ~= nil and #state.store:list() == 0 end, "selected session did not receive context")
  equal(fake_manager.target, "target"); equal(fake_manager.message.workspace, workspace)
  equal(fake_manager.message.instruction, "Continue in the selected session")
  equal(vim.api.nvim_buf_get_name(0), "acp://session/target")
  truthy(table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find("Continued", 1, true))
  vim.api.nvim_buf_delete(source_buf, { force = true }); app._reset()
end)

test("stale context blocks both sends and preserves the draft and staging", function()
  local app = require("acp_nvim").setup({ idle_timeout = 0 })
  local state = app._state
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. ".lua")
  app.add_context(buf, 1, 1); state.store:stage_all(true)
  state.instruction = "Keep this draft"
  vim.api.nvim_buf_delete(buf, { force = true })
  local list = app.open_context()
  truthy(table.concat(vim.api.nvim_buf_get_lines(list, 0, -1, false)):find("(stale)", 1, true))
  equal(vim.api.nvim_buf_get_lines(state.context_preview_buf, 0, 1, false), { "# Stale context" })
  local original_notify, notices = vim.notify, {}
  vim.notify = function(message) notices[#notices + 1] = message end
  vim.fn.maparg("s", "n", false, true).callback()
  vim.fn.maparg("S", "n", false, true).callback()
  vim.notify = original_notify
  equal(#notices, 2); truthy(notices[1]:find("stale context", 1, true))
  equal(state.manager.client, nil); equal(state.session_picker, nil)
  equal(state.instruction, "Keep this draft"); truthy(state.store:list()[1].staged)
  app._reset()
end)

test("context list actions update the separate source preview", function()
  local app = require("acp_nvim")
  app.setup({ idle_timeout = 0 })
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. ".lua")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "two" })
  vim.api.nvim_set_current_buf(buf); app.add_context(buf, 1, 2)
  local context_buf = app.open_context(); local context_line
  for line, id in pairs(app._state.context_line_ids) do if id == 1 then context_line = line; break end end
  truthy(context_line, "context list row was not associated with its context")
  local preview = table.concat(vim.api.nvim_buf_get_lines(app._state.context_preview_buf, 0, -1, false), "\n")
  truthy(preview:find("one\ntwo", 1, true), "source preview omitted selected context")
  equal(vim.bo[app._state.context_preview_buf].filetype, "lua")
  vim.api.nvim_win_set_cursor(0, { context_line, 0 }); vim.fn.maparg("x", "n", false, true).callback()
  equal(app._state.store:get(1).staged, true)
  app._state.context_layout:close()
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

test("permission notifications queue per session, refresh the transcript and cancel outstanding replies", function()
  local app = require("acp_nvim").setup({ idle_timeout = 0, permission_presentation = "notify" })
  local state, replies, choices = app._state, {}, {}
  local manager = state.manager
  local options
  manager.client_factory = function(opts)
    options = opts
    return {
      start = function(self, cb) self.state = "ready"; cb(); return true end,
      notify = function(_, method) equal(method, "session/cancel"); return true end,
      stop = function() end,
    }
  end
  manager:connect()
  manager.sessions.a = { id = "a", status = "running", connection_state = "attached", queue = {},
    transcript = require("acp_nvim.sessions.transcript").new() }
  local buf = assert(require("acp_nvim.ui.session").open(state, "a"))
  local function displayed(text)
    return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false)):find(text, 1, true)
  end
  local function ask(session, id)
    options.on_permission({ sessionId = session, options = { { optionId = id } } }, function(value)
      replies[#replies + 1] = { id, value.outcome.optionId or value.outcome.outcome }
    end)
  end
  local original = vim.ui.select
  vim.ui.select = function(items, _, cb) choices[#choices + 1] = function() cb(items[1]) end end
  ask("a", "first"); ask("b", "other"); ask("a", "second")
  local respond = vim.fn.maparg("p", "n", false, true).callback
  respond(); respond()
  local visible = vim.wait(200, function() return displayed("2 pending") end)
  choices[1](); choices[1]()
  respond(); ask("a", "third")
  vim.fn.maparg("c", "n", false, true).callback()
  choices[#choices]()
  ask("a", "late")
  state.present_permission("b")
  choices[#choices]()
  vim.ui.select = original
  truthy(visible); equal(#choices, 3)
  equal(replies, { { "first", "first" }, { "second", "cancelled" }, { "third", "cancelled" },
    { "late", "cancelled" }, { "other", "other" } })
  wait_for(function() return not displayed("Permission required") end)
  app._reset()
end)

test("automatic permission selectors serialize, dismiss individually and expire on disconnect", function()
  local app = require("acp_nvim").setup({ idle_timeout = 0 })
  local state, replies, choices = app._state, {}, {}
  local original = vim.ui.select
  vim.ui.select = function(items, opts, cb)
    choices[#choices + 1] = { id = items[1].optionId, prompt = opts.prompt, answer = cb }
  end
  for _, id in ipairs({ "one", "two", "three" }) do
    state.manager.on_permission({ sessionId = "test", toolCall = { title = "Read file" }, options = { { optionId = id } } },
      function(value) replies[#replies + 1] = value.outcome.outcome end)
  end
  vim.wait(200, function() return #choices > 0 end)
  local first_count = #choices
  choices[1].answer(nil)
  vim.wait(200, function() return #choices > 1 end)
  state.manager:stop()
  choices[2].answer({ optionId = "two" })
  vim.ui.select = original
  equal(first_count, 1); equal(#choices, 2)
  equal(choices[1].id, "one"); equal(choices[2].id, "two")
  truthy(choices[1].prompt:find("test", 1, true)); truthy(choices[1].prompt:find("Read file", 1, true))
  equal(replies, { "cancelled" }); equal(state.permissions.test, nil)
  app._reset()
end)

test("setup reload handles an existing named context buffer and replaces mappings", function()
  local app = require("acp_nvim")
  local legacy = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(legacy, "acp://context")
  app.setup({ idle_timeout = 0, mappings = { open_context = "<leader>ao" } })
  local old = app.open_context()
  equal(vim.api.nvim_buf_is_valid(legacy), false)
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
  local callbacks, list_calls, list_params, load_params = nil, 0, {}, nil
  local fake = { state = "disconnected", capabilities = { loadSession = true, sessionCapabilities = { list = {} } } }
  function fake:start(cb) self.state = "ready"; cb(); return true end
  function fake:request(method, params, cb)
    if method == "session/list" then
      list_calls = list_calls + 1
      list_params[#list_params + 1] = vim.deepcopy(params)
      if not params.cursor then cb(nil, { sessions = { { sessionId = "old", cwd = "/tmp/history", title = "Earlier" } }, nextCursor = "next" })
      else cb(nil, { sessions = { { sessionId = "older", cwd = "/tmp/other" } } }) end
    elseif method == "session/load" then
      load_params = vim.deepcopy(params)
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
  equal(vim.json.encode(list_params[1]), "{}"); equal(list_params[2], { cursor = "next" })
  local loaded
  manager:attach("old", function(err, session) equal(err, nil); loaded = session end)
  equal(loaded.status, "idle"); equal(loaded.cwd, "/tmp/history"); equal(load_params.cwd, "/tmp/history")
  equal(loaded.transcript.events[1].text, "history")
  local entry
  for _, candidate in ipairs(manager:entries(manager.process_cwd)) do if candidate.id == "old" then entry = candidate end end
  equal(entry.session, loaded); equal(entry.status, "idle")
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

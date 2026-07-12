local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.runtimepath:prepend(root)

local failures = 0
local count = 0

local function equal(actual, expected, message)
  if not vim.deep_equal(actual, expected) then
    error((message or "values differ") .. "\nexpected: " .. vim.inspect(expected) .. "\nactual: " .. vim.inspect(actual), 2)
  end
end

local function truthy(value, message)
  if not value then error(message or "expected a truthy value", 2) end
end

local function wait_for(predicate, message, timeout)
  truthy(vim.wait(timeout or 2000, predicate, 10), message or "timed out")
end

local function test(name, body)
  count = count + 1
  local ok, err = xpcall(body, debug.traceback)
  if ok then io.stdout:write("ok " .. count .. " - " .. name .. "\n")
  else failures = failures + 1; io.stderr:write("not ok " .. count .. " - " .. name .. "\n" .. err .. "\n") end
end

test("process frames partial JSON messages", function()
  local Process = require("acp_nvim.transport.process")
  local lines = {}
  local process = Process.new({ command = { "unused" }, on_message = function(line) lines[#lines + 1] = line end })
  process:_stdout('{"one":')
  equal(#lines, 0)
  process:_stdout('1}\n')
  equal(lines, { '{"one":1}' })
end)

test("process frames multiple messages in one chunk", function()
  local Process = require("acp_nvim.transport.process")
  local lines = {}
  local process = Process.new({ command = { "unused" }, on_message = function(line) lines[#lines + 1] = line end })
  process:_stdout('{"one":1}\n{"two":2}\n')
  equal(lines, { '{"one":1}', '{"two":2}' })
end)

test("JSON-RPC correlates requests and responses", function()
  local JsonRpc = require("acp_nvim.transport.jsonrpc")
  local sent, result = {}, nil
  local rpc = JsonRpc.new({ send = function(message) sent[#sent + 1] = message; return true end })
  local id = rpc:request("example", { value = 1 }, function(err, value) equal(err, nil); result = value end)
  equal(id, 1); equal(sent[1].id, 1)
  rpc:handle_line(vim.json.encode({ jsonrpc = "2.0", id = id, result = { answer = 42 } }))
  equal(result, { answer = 42 }); equal(next(rpc.pending), nil)
end)

test("JSON-RPC handles incoming requests", function()
  local JsonRpc = require("acp_nvim.transport.jsonrpc")
  local sent = {}
  local rpc = JsonRpc.new({ send = function(message) sent[#sent + 1] = message; return true end })
  rpc:on_request("client/question", function(params) return { echoed = params.value } end)
  rpc:handle_line(vim.json.encode({ jsonrpc = "2.0", id = 9, method = "client/question", params = { value = "yes" } }))
  equal(sent[1], { jsonrpc = "2.0", id = 9, result = { echoed = "yes" } })
end)

test("JSON-RPC times out pending requests", function()
  local JsonRpc = require("acp_nvim.transport.jsonrpc")
  local received
  local rpc = JsonRpc.new({ timeout = 20, send = function() return true end })
  rpc:request("slow", {}, function(err) received = err end)
  wait_for(function() return received ~= nil end, "timeout callback did not run", 500)
  equal(received.code, JsonRpc.errors.timeout); equal(next(rpc.pending), nil)
end)

test("malformed JSON does not corrupt a later message", function()
  local JsonRpc = require("acp_nvim.transport.jsonrpc")
  local errors, notified = 0, false
  local rpc = JsonRpc.new({ send = function() return true end, on_error = function() errors = errors + 1 end })
  rpc:on_notification("valid", function() notified = true end)
  local ok = rpc:handle_line("{broken")
  equal(ok, nil)
  rpc:handle_line(vim.json.encode({ jsonrpc = "2.0", method = "valid", params = {} }))
  equal(errors, 1); truthy(notified)
end)

test("configuration rejects malformed and unknown agent commands", function()
  local config = require("acp_nvim.config")
  local resolved, err = config.resolve({ agents = { opencode = { command = {} } } })
  equal(resolved, nil); truthy(err:match("non%-empty list"))
  resolved, err = config.resolve({ default_agent = "missing" })
  equal(resolved, nil); truthy(err:match("not configured"))
  resolved = assert(config.resolve())
  equal(resolved.agents.codex.command, { "pnpm", "dlx", "@agentclientprotocol/codex-acp" })
  equal(resolved.default_action, "context")
  equal(resolved.reload_changed_buffers, false)
  equal(resolved.mappings.review, false)
  equal(resolved.prompt.scope, "selection")
  equal(resolved.persistence.project_state, false)
  equal(resolved.review.max_history, 20)
  resolved = assert(config.resolve({ agents = { codex = { model = "configured-model" } } }))
  equal(resolved.agents.codex.model, "configured-model")
  equal(require("acp_nvim.agents").get(resolved, "codex").model, "configured-model")
  equal(require("acp_nvim.agents").models(resolved).codex, "configured-model")
  resolved, err = config.resolve({ agents = { codex = { model = "" } } })
  equal(resolved, nil); truthy(err:match("agents.codex.model"))
  equal(assert(config.resolve({ default_action = "run" })).default_action, "run")
  resolved, err = config.resolve({ default_action = "queue" })
  equal(resolved, nil); truthy(err:match("default_action"))
  resolved, err = config.resolve({ reload_changed_buffers = "yes" })
  equal(resolved, nil); truthy(err:match("reload_changed_buffers"))
  resolved, err = config.resolve({ prompt = { scope = "wide" } })
  equal(resolved, nil); truthy(err:match("prompt.scope"))
  resolved, err = config.resolve({ review = { max_history = -1 } })
  equal(resolved, nil); truthy(err:match("review.max_history"))
end)

test("instruction input uses configured models and follows agent changes", function()
  local Input = require("acp_nvim.ui.input")
  local submitted
  local original_select = vim.ui.select
  vim.ui.select = function(_, _, callback) callback("other") end
  local buf = Input.open({
    title = "Configured model", agent = "fake", agents = { "fake", "other" },
    model = "fake-default", models = { fake = "fake-default", other = "other-default" },
    on_submit = function(_, _, agent, model) submitted = { agent = agent, model = model } end,
  })
  equal(Input.active.model, { value = "fake-default", name = "fake-default" })
  vim.cmd("stopinsert")
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-a>", true, false, true), "x", false)
  wait_for(function() return Input.active and Input.active.agent == "other" end)
  equal(Input.active.model, { value = "other-default", name = "other-default" })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Run it" })
  vim.cmd("wq")
  wait_for(function() return submitted ~= nil end)
  equal(submitted, { agent = "other", model = "other-default" })
  vim.ui.select = original_select
end)

test("ACP client capabilities encode as an empty JSON object", function()
  local capabilities = require("acp_nvim.protocol.capabilities")
  equal(vim.json.encode({ clientCapabilities = capabilities.client() }), '{"clientCapabilities":{}}')
end)

test(":wq submits an ACP instruction without closing the editor", function()
  local Input = require("acp_nvim.ui.input")
  local submitted
  local original_buf = vim.api.nvim_get_current_buf()
  local windows = #vim.api.nvim_list_wins()
  local buf = Input.open({
    title = "Test instruction",
    agent = "fake",
    agents = { "fake" },
    on_submit = function(instruction, action, agent)
      submitted = { instruction = instruction, action = action, agent = agent }
    end,
  })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Apply this change" })
  vim.cmd("stopinsert")
  vim.cmd("wq")
  wait_for(function() return submitted ~= nil end, ":wq did not submit the instruction")
  equal(submitted, { instruction = "Apply this change", action = "run", agent = "fake" })
  equal(#vim.api.nvim_list_wins(), windows)
  equal(Input.active, nil)
  equal(vim.api.nvim_buf_is_valid(buf), false)
  equal(vim.bo[original_buf].modified, false)
end)

test("instruction mode toggles to context and accepts an empty write", function()
  local Input = require("acp_nvim.ui.input")
  local submitted
  local buf = Input.open({
    title = "Test modes", agent = "fake", agents = { "fake" }, actions = { "run", "context" },
    on_submit = function(instruction, action) submitted = { instruction = instruction, action = action } end,
  })
  vim.cmd("stopinsert")
  vim.api.nvim_feedkeys("m", "x", false)
  truthy(vim.wait(100, function() return Input.active and Input.active.action == "context" end), "mode did not toggle")
  vim.cmd("wq")
  wait_for(function() return submitted ~= nil end, "context mode did not submit")
  equal(submitted, { instruction = "", action = "context" })
  equal(vim.api.nvim_buf_is_valid(buf), false)
end)

test("instruction input selects an agent-provided model for one run", function()
  local Input = require("acp_nvim.ui.input")
  local submitted
  local buf = Input.open({
    title = "Test model", agent = "fake", agents = { "fake" },
    on_model = function(agent, callback)
      equal(agent, "fake")
      callback(nil, { value = "fake-deep", name = "Fake Deep" })
    end,
    on_submit = function(instruction, action, agent, model)
      submitted = { instruction = instruction, action = action, agent = agent, model = model }
    end,
  })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Use the selected model" })
  vim.cmd("stopinsert")
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-m>", true, false, true), "x", false)
  wait_for(function() return Input.active and Input.active.model ~= nil end, "model picker did not update the instruction")
  equal(Input.active.model, { value = "fake-deep", name = "Fake Deep" })
  vim.cmd("wq")
  wait_for(function() return submitted ~= nil end)
  equal(submitted, {
    instruction = "Use the selected model", action = "run", agent = "fake", model = "fake-deep",
  })
end)

local function fixture_buffer(lines)
  local path = vim.fn.tempname() .. ".lua"
  vim.fn.writefile(lines, path)
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(bufnr, path)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  return bufnr, path
end

local function cleanup_buffer(bufnr, path)
  if vim.api.nvim_buf_is_valid(bufnr) then vim.api.nvim_buf_delete(bufnr, { force = true }) end
  vim.fn.delete(path)
end

test("anchor captures a zero-based end-exclusive range", function()
  local Anchor = require("acp_nvim.tasks.anchor")
  local bufnr, path = fixture_buffer({ "local one = 1", "local two = 2", "return one + two" })
  local anchor = assert(Anchor.capture(bufnr, 1, 6, 1, 9))
  equal(anchor.start_line, 1); equal(anchor.start_col, 6)
  equal(anchor.end_line, 1); equal(anchor.end_col, 9)
  equal(anchor.selected_text, "two")
  equal(anchor.selected_hash, vim.fn.sha256("two"))
  cleanup_buffer(bufnr, path)
end)

test("anchor extmark moves with buffer edits", function()
  local Anchor = require("acp_nvim.tasks.anchor")
  local bufnr, path = fixture_buffer({ "first", "target", "last" })
  local anchor = assert(Anchor.capture(bufnr, 1, 0, 1, 6))
  vim.api.nvim_buf_set_lines(bufnr, 0, 0, false, { "inserted" })
  local current = Anchor.current(anchor, bufnr)
  equal(current.start_line, 2); equal(current.text, "target")
  cleanup_buffer(bufnr, path)
end)

test("anchor restores at its exact original location", function()
  local Anchor = require("acp_nvim.tasks.anchor")
  local bufnr, path = fixture_buffer({ "before", "target()", "after" })
  local anchor = assert(Anchor.capture(bufnr, 1, 0, 1, 8))
  Anchor.detach(anchor)
  truthy(Anchor.restore(anchor, { bufnr = bufnr }))
  equal(anchor.start_line, 1)
  cleanup_buffer(bufnr, path)
end)

test("anchor restores a nearby moved selection", function()
  local Anchor = require("acp_nvim.tasks.anchor")
  local bufnr, path = fixture_buffer({ "before", "target()", "after" })
  local anchor = assert(Anchor.capture(bufnr, 1, 0, 1, 8))
  Anchor.detach(anchor)
  vim.api.nvim_buf_set_lines(bufnr, 0, 0, false, { "new line" })
  truthy(Anchor.restore(anchor, { bufnr = bufnr }))
  equal(anchor.start_line, 2)
  cleanup_buffer(bufnr, path)
end)

test("anchor context disambiguates duplicate selected text", function()
  local Anchor = require("acp_nvim.tasks.anchor")
  local bufnr, path = fixture_buffer({ "first context", "same()", "middle", "second context", "same()", "tail" })
  local anchor = assert(Anchor.capture(bufnr, 4, 0, 4, 6))
  Anchor.detach(anchor)
  anchor.start_line, anchor.end_line = 20, 20
  truthy(Anchor.restore(anchor, { bufnr = bufnr, nearby_lines = 100 }))
  equal(anchor.start_line, 4)
  cleanup_buffer(bufnr, path)
end)

test("unresolved anchors become detectable as stale", function()
  local Anchor = require("acp_nvim.tasks.anchor")
  local bufnr, path = fixture_buffer({ "before", "target()", "after" })
  local anchor = assert(Anchor.capture(bufnr, 1, 0, 1, 8))
  Anchor.detach(anchor)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "selection was removed" })
  local ok, err = Anchor.restore(anchor, { bufnr = bufnr })
  equal(ok, nil); truthy(err:match("could not be located"))
  cleanup_buffer(bufnr, path)
end)

test("task model enforces transitions and preserves attempts", function()
  local Model = require("acp_nvim.tasks.model")
  local task = Model.new({ project_root = "/tmp/project", instruction = "change it", provider = "fake" })
  truthy(Model.transition(task, "queued"))
  local ok, err = Model.transition(task, "completed")
  equal(ok, nil); truthy(err:match("invalid task transition"))
  truthy(Model.transition(task, "running"))
  local first = Model.begin_attempt(task)
  Model.finish_attempt(task, "failed", { error = "boom" })
  truthy(Model.transition(task, "failed", "boom"))
  truthy(Model.transition(task, "queued"))
  Model.begin_attempt(task)
  equal(#task.attempts, 2); equal(first.status, "failed")
end)

test("persistence atomically restores anchors and handles corruption", function()
  local Persistence = require("acp_nvim.persistence")
  local Anchor = require("acp_nvim.tasks.anchor")
  local state_dir = vim.fn.tempname()
  local store = Persistence.new({ base_dir = state_dir })
  local root = "/tmp/acp-project"
  local anchor = {
    path = "/tmp/file.lua", start_line = 0, start_col = 0, end_line = 0, end_col = 6,
    selected_text = "target", selected_hash = vim.fn.sha256("target"), context_before = {}, context_after = {},
    extmark_id = 42, buffer_changedtick = 9,
  }
  truthy(store:save_tasks(root, { { id = "one", anchor = Anchor.serializable(anchor) } }))
  local loaded = store:load_tasks(root)
  equal(loaded[1].anchor.selected_text, "target")
  equal(loaded[1].anchor.extmark_id, nil)
  equal(#vim.fn.glob(store:project_dir(root) .. "/*.tmp-*", false, true), 0)
  vim.fn.writefile({ "not json" }, store:path(root, "tasks"))
  local recovered, err = store:load_tasks(root)
  equal(recovered, {}); truthy(err:match("corrupt"))
  truthy(#vim.fn.glob(store:project_dir(root) .. "/tasks.json.corrupt-*", false, true) == 1)
  vim.fn.delete(state_dir, "rf")
end)

test("disabled project persistence neither loads nor writes contexts or reviews", function()
  local Persistence = require("acp_nvim.persistence")
  local base_dir, root = vim.fn.tempname(), "/tmp/project"
  local store = Persistence.new({ base_dir = base_dir, project_state_enabled = false })
  truthy(store:save_tasks(root, { { id = "review" } }))
  truthy(store:save_queue(root, { contexts = { { id = "context" } } }))
  equal(store:load_tasks(root), {})
  equal(store:load_queue(root), { state = "idle", order = {} })
  equal(vim.uv.fs_stat(base_dir), nil)
end)

test("prompt construction uses unsaved buffer contents", function()
  local Anchor = require("acp_nvim.tasks.anchor")
  local Prompt = require("acp_nvim.tasks.prompt")
  local Model = require("acp_nvim.tasks.model")
  local bufnr, path = fixture_buffer({ "local value = 1", "return value" })
  local anchor = assert(Anchor.capture(bufnr, 0, 0, 0, 15))
  vim.api.nvim_buf_set_text(bufnr, 0, 14, 0, 15, { "2" })
  local task = Model.new({ project_root = vim.fs.dirname(path), anchor = anchor, instruction = "Increase the value", provider = "fake" })
  local prompt, metadata = Prompt.build(task)
  truthy(prompt:match("local value = 2", 1, true))
  truthy(not prompt:match("local value = 1", 1, true))
  truthy(prompt:match("Do not edit surrounding lines", 1, true))
  equal(metadata.range.text, "local value = 2")
  cleanup_buffer(bufnr, path)
end)

test("prompt construction combines multiple file contexts into one instruction", function()
  local Anchor = require("acp_nvim.tasks.anchor")
  local Prompt = require("acp_nvim.tasks.prompt")
  local Model = require("acp_nvim.tasks.model")
  local first_buf, first_path = fixture_buffer({ "local first = true", "return first" })
  local second_buf, second_path = fixture_buffer({ "local second = false", "return second" })
  local first = assert(Anchor.capture(first_buf, 0, 0, 0, 18))
  local second = assert(Anchor.capture(second_buf, 0, 0, 0, 20))
  vim.api.nvim_buf_set_text(second_buf, 0, 15, 0, 20, { "true" })
  local task = Model.new({
    project_root = vim.fs.dirname(first_path), anchor = first, anchors = { first, second },
    instruction = "Make these flags consistent", provider = "fake",
  })
  local prompt, metadata = Prompt.build(task)
  truthy(prompt:match("## Context 1", 1, true)); truthy(prompt:match("## Context 2", 1, true))
  truthy(prompt:match("local first = true", 1, true)); truthy(prompt:match("local second = true", 1, true))
  truthy(prompt:match("Treat every selected range as a strict edit boundary", 1, true))
  equal(#metadata.contexts, 2)
  cleanup_buffer(first_buf, first_path); cleanup_buffer(second_buf, second_path)
end)

test("prompt construction distinguishes a primary target from supporting context", function()
  local Anchor = require("acp_nvim.tasks.anchor")
  local Model = require("acp_nvim.tasks.model")
  local Prompt = require("acp_nvim.tasks.prompt")
  local bufnr, path = fixture_buffer({ "local primary = true", "local supporting = primary", "return supporting" })
  local primary = assert(Anchor.capture(bufnr, 0, 0, 0, 20))
  local supporting = assert(Anchor.capture(bufnr, 1, 0, 1, 26))
  local task = Model.new({
    project_root = vim.fs.dirname(path), anchor = primary, anchors = { primary, supporting },
    instruction = "Update the primary value", provider = "fake",
    metadata = { primary_context = true, context_instructions = { "", "Keep the helper consistent" } },
  })
  local prompt = assert(Prompt.build(task, { scope = "selection", extra_instructions = "Prefer concise comments." }))
  truthy(prompt:find("## Primary target", 1, true))
  truthy(prompt:find("## Supporting context 1", 1, true))
  truthy(prompt:find("### Instruction for this context\nKeep the helper consistent", 1, true))
  truthy(prompt:find("Modify only the selected lines in the primary target", 1, true))
  truthy(prompt:find("Do not edit surrounding lines", 1, true))
  truthy(prompt:find("## Additional client instructions\nPrefer concise comments.", 1, true))
  cleanup_buffer(bufnr, path)
end)

test("prompt transform can replace the final generated prompt", function()
  local Anchor = require("acp_nvim.tasks.anchor")
  local Model = require("acp_nvim.tasks.model")
  local Prompt = require("acp_nvim.tasks.prompt")
  local bufnr, path = fixture_buffer({ "return true" })
  local anchor = assert(Anchor.capture(bufnr, 0, 0, 0, 11))
  local task = Model.new({ project_root = vim.fs.dirname(path), anchor = anchor, instruction = "Explain", provider = "fake" })
  local prompt = assert(Prompt.build(task, {
    scope = "selection", extra_instructions = "",
    transform = function(generated) return "CUSTOM\n" .. generated end,
  }))
  truthy(prompt:find("CUSTOM\n", 1, true) == 1)
  cleanup_buffer(bufnr, path)
end)

test("execution failures notify and populate the transcript before session creation", function()
  local Anchor = require("acp_nvim.tasks.anchor")
  local Execution = require("acp_nvim.tasks.execution")
  local Model = require("acp_nvim.tasks.model")
  local Transcript = require("acp_nvim.sessions.transcript")
  local bufnr, path = fixture_buffer({ "return true" })
  local task = Model.new({
    project_root = vim.fs.dirname(path), anchor = assert(Anchor.capture(bufnr, 0, 0, 0, 11)),
    instruction = "Change it", provider = "fake",
  })
  local notified, completed_error
  local app = {
    config = { prompt = { transform = function() error("broken transform") end } },
    state = { transcript = Transcript.new() },
    notify = function(message, level) notified = { message = message, level = level } end,
  }
  Execution.run(app, task, function(err) completed_error = err end)
  truthy(completed_error:match("prompt.transform failed"))
  truthy(notified.message:match("Task failed: prompt.transform failed")); equal(notified.level, vim.log.levels.ERROR)
  equal(#app.state.transcript.entries, 1); equal(app.state.transcript.entries[1].kind, "error")
  truthy(app.state.transcript.entries[1].text:match("Task failed: prompt.transform failed"))
  cleanup_buffer(bufnr, path)
end)

test("session index falls back locally and deduplicates provider results", function()
  local Index = require("acp_nvim.sessions.index")
  local Persistence = require("acp_nvim.persistence")
  local state_dir = vim.fn.tempname()
  local index = Index.new(Persistence.new({ base_dir = state_dir }))
  index:upsert({ provider = "fake", session_id = "one", cwd = "/tmp/project", title = "Local title", updated_at = "2026-01-01T00:00:00Z" })
  equal(#index:all({ provider = "fake" }), 1)
  local merged = index:merge_provider("fake", {
    { sessionId = "one", cwd = "/tmp/project", title = "Provider title", updatedAt = "2026-01-02T00:00:00Z" },
    { sessionId = "two", cwd = "/tmp/other", title = "Second", updatedAt = "2026-01-03T00:00:00Z" },
  })
  equal(#merged, 2); equal(index:get("fake", "one").title, "Provider title")
  local reloaded = Index.new(Persistence.new({ base_dir = state_dir }))
  equal(reloaded:get("fake", "one").availability, "local_only")
  vim.fn.delete(state_dir, "rf")
end)

test("transcript restoration preserves order without duplicate events", function()
  local Transcript = require("acp_nvim.sessions.transcript")
  local transcript = Transcript.new()
  local events = {
    { kind = "user", session_id = "one", message_id = "u1", text = "question", timestamp = 1 },
    { kind = "agent", session_id = "one", message_id = "a1", text = "answer", timestamp = 2 },
    { kind = "plan", session_id = "one", event_id = "p1", entries = { { content = "step" } }, timestamp = 3 },
  }
  equal(transcript:restore(events), 3)
  equal(transcript:restore(events), 0)
  equal(#transcript:events_for("one"), 3)
  equal(transcript.entries[2].text, "answer")
end)

test("session operations reject absent capabilities", function()
  local Manager = require("acp_nvim.sessions.manager")
  local Transcript = require("acp_nvim.sessions.transcript")
  local connection = { agent_name = "none", agent_capabilities = {}, initialization_state = "initialized" }
  local manager = Manager.new(connection, Transcript.new())
  local ok, list_err = manager:list({}, function() end)
  equal(ok, nil); truthy(list_err:match("local indexed sessions"))
  local load_ok, load_err = manager:load("id", "/tmp", function() end)
  equal(load_ok, nil); truthy(load_err:match("cached transcript"))
  local resume_ok, resume_err = manager:resume("id", "/tmp", function() end)
  equal(resume_ok, nil); truthy(resume_err:match("session/load"))
end)

test("session discovery falls back to the offline local index", function()
  local Actions = require("acp_nvim.sessions.actions")
  local Index = require("acp_nvim.sessions.index")
  local Persistence = require("acp_nvim.persistence")
  local state_dir = vim.fn.tempname()
  local index = Index.new(Persistence.new({ base_dir = state_dir }))
  index:upsert({ provider = "fake", session_id = "offline", cwd = "/tmp/project", title = "Offline session" })
  local app = { state = {}, sessions_index = function() return index end }
  local discovered, warning
  Actions.discover(app, { query = "offline" }, function(err, entries, note) equal(err, nil); discovered, warning = entries, note end)
  equal(#discovered, 1); truthy(warning:match("local index"))
  vim.fn.delete(state_dir, "rf")
end)

local function permission_params(session_id, kind, command)
  return {
    sessionId = session_id,
    toolCall = {
      toolCallId = "tool-1", title = "Run formatter", kind = kind or "execute",
      rawInput = { command = command or "pnpm test", rationale = "Validate the change", env = { SECRET = "hidden" } },
      locations = { { path = "/tmp/project/file.lua" } },
    },
    options = {
      { optionId = "allow", name = "Allow once", kind = "allow_once" },
      { optionId = "deny", name = "Deny", kind = "reject_once" },
    },
  }
end

test("permission decisions transition state and remain session scoped", function()
  local Controller = require("acp_nvim.permissions.controller")
  local Persistence = require("acp_nvim.persistence")
  local Transcript = require("acp_nvim.sessions.transcript")
  local state_dir, opened, states, resolved = vim.fn.tempname(), {}, {}, {}
  local ui = { open = function(request, actions) opened[#opened + 1] = { request = request, actions = actions } end }
  local controller = Controller.new({
    store = Persistence.new({ base_dir = state_dir }), transcript = Transcript.new(), ui = ui,
    on_state = function(state) states[#states + 1] = state end,
  })
  local params = permission_params("session-one")
  controller:handle(params, function(id, outcome) resolved[#resolved + 1] = { id, outcome } end, { agent = "fake", cwd = "/tmp/project" })
  equal(states[1], "waiting_permission"); equal(opened[1].request.files[1], "/tmp/project/file.lua")
  opened[1].actions.allow_session()
  equal(resolved[1], { "allow", "selected" }); equal(states[2], "running")
  controller:handle(params, function(id, outcome) resolved[#resolved + 1] = { id, outcome } end, { agent = "fake", cwd = "/tmp/project" })
  equal(#opened, 1); equal(resolved[2], { "allow", "selected" })
  controller:clear_session("session-one")
  controller:handle(params, function() end, { agent = "fake", cwd = "/tmp/project" })
  equal(#opened, 2)
  local history = Persistence.new({ base_dir = state_dir }):load_global("permissions", {})
  truthy(#history >= 2); equal(history[1].command, nil)
  vim.fn.delete(state_dir, "rf")
end)

test("sensitive permission operations are never remembered", function()
  local Controller = require("acp_nvim.permissions.controller")
  local Persistence = require("acp_nvim.persistence")
  local Transcript = require("acp_nvim.sessions.transcript")
  local state_dir, opened = vim.fn.tempname(), {}
  local controller = Controller.new({
    store = Persistence.new({ base_dir = state_dir }), transcript = Transcript.new(),
    ui = { open = function(_, actions) opened[#opened + 1] = actions end },
  })
  local params = permission_params("danger", "delete", "rm -rf generated")
  controller:handle(params, function() end, { agent = "fake", cwd = "/tmp/project" })
  opened[1].allow_session()
  controller:handle(params, function() end, { agent = "fake", cwd = "/tmp/project" })
  equal(#opened, 2)
  vim.fn.delete(state_dir, "rf")
end)

test("permission controller never selects provider-wide allow options", function()
  local Controller = require("acp_nvim.permissions.controller")
  local Persistence = require("acp_nvim.persistence")
  local Transcript = require("acp_nvim.sessions.transcript")
  local state_dir, actions, resolved = vim.fn.tempname(), nil, nil
  local params = permission_params("no-global")
  params.options = { { optionId = "global", name = "Always allow", kind = "allow_always" } }
  local controller = Controller.new({
    store = Persistence.new({ base_dir = state_dir }), transcript = Transcript.new(),
    ui = { open = function(_, values) actions = values end },
  })
  controller:handle(params, function(id, outcome) resolved = { id, outcome } end, { agent = "fake", cwd = "/tmp" })
  actions.allow_session()
  equal(resolved, { nil, "cancelled" })
  vim.fn.delete(state_dir, "rf")
end)

test("permission wait pauses and resolution resumes queue state", function()
  local Permission = require("acp_nvim.permissions.controller")
  local Persistence = require("acp_nvim.persistence")
  local Queue = require("acp_nvim.tasks.queue")
  local Transcript = require("acp_nvim.sessions.transcript")
  local Model = require("acp_nvim.tasks.model")
  local state_dir, permission_actions = vim.fn.tempname(), nil
  local queue = Queue.new({ review_policy = "never", executor = function() end })
  local task = Model.new({ id = "permission-task", project_root = "/tmp", instruction = "x", provider = "fake" })
  queue:add(task); queue:start()
  local permission = Permission.new({
    store = Persistence.new({ base_dir = state_dir }), transcript = Transcript.new(),
    ui = { open = function(_, actions) permission_actions = actions end },
    on_state = function(state)
      if state == "waiting_permission" then Model.transition(task, state); queue:pause("waiting for agent permission")
      elseif state == "running" then Model.transition(task, state); queue:resume() end
    end,
  })
  permission:handle(permission_params("one"), function() end, { agent = "fake", cwd = "/tmp" })
  equal(task.status, "waiting_permission"); equal(queue.state, "paused")
  permission_actions.allow_once()
  equal(task.status, "running"); equal(queue.state, "running")
  vim.fn.delete(state_dir, "rf")
end)

local function queue_task(id, dependencies)
  return require("acp_nvim.tasks.model").new({
    id = id, project_root = "/tmp/project", instruction = id, provider = "fake", dependencies = dependencies or {},
  })
end

test("execution registry refuses a second pending harness run", function()
  local Queue = require("acp_nvim.tasks.queue")
  local queue = Queue.new({ review_policy = "never", executor = function() end })
  truthy(queue:add(queue_task("one")))
  local added, err = queue:add(queue_task("two"))
  equal(added, nil); truthy(err:match("combined into one run"))
end)

test("a harness run pauses after failure", function()
  local Queue = require("acp_nvim.tasks.queue")
  local started = {}
  local queue = Queue.new({ review_policy = "none", executor = function(task, done) started[#started + 1] = task.id; done("boom") end })
  queue:add(queue_task("one")); queue:start()
  equal(started, { "one" }); equal(queue.state, "paused")
  equal(queue:get("one").status, "failed")
end)

test("harness cancellation ends the single active run", function()
  local Queue = require("acp_nvim.tasks.queue")
  local active_done, cancelled
  local queue = Queue.new({
    review_policy = "none",
    executor = function(_, done) active_done = done end,
    cancel_executor = function() cancelled = true; return true end,
  })
  queue:add(queue_task("one")); queue:start()
  truthy(queue:cancel()); truthy(cancelled); equal(queue:get("one").status, "cancelled")
  active_done("cancelled")
  equal(queue.active_task_id, nil); equal(queue.state, "idle")
end)

test("queue retries preserve attempt history", function()
  local Queue = require("acp_nvim.tasks.queue")
  local calls = 0
  local queue = Queue.new({ review_policy = "none", executor = function(_, done) calls = calls + 1; if calls == 1 then done("fail") else done(nil, {}) end end })
  local task = queue_task("one"); queue:add(task); queue:start()
  equal(task.status, "failed"); equal(#task.attempts, 1)
  queue:retry(task.id); queue:resume()
  equal(task.status, "completed"); equal(#task.attempts, 2); equal(task.attempts[1].status, "failed")
end)

test("harness refuses stale context before execution", function()
  local Queue = require("acp_nvim.tasks.queue")
  local executed = false
  local queue = Queue.new({
    executor = function() executed = true end,
    validate = function() return nil, "selection disappeared" end,
  })
  local task = queue_task("stale")
  queue:add(task); queue:start()
  equal(task.status, "stale"); equal(queue.state, "paused"); equal(executed, false)
end)

test("after-each review pauses the completed harness run", function()
  local Queue = require("acp_nvim.tasks.queue")
  local started = {}
  local queue = Queue.new({ executor = function(task, done) started[#started + 1] = task.id; done(nil, {}) end })
  queue:add(queue_task("one")); queue:start()
  equal(queue:get("one").status, "needs_review"); equal(queue.state, "paused"); equal(started, { "one" })
end)

test("review history pruning keeps pending reviews and newest settled records", function()
  local Controller = require("acp_nvim.tasks.controller")
  local Persistence = require("acp_nvim.persistence")
  local state_dir = vim.fn.tempname()
  local controller = Controller.new({
    root = "/tmp/project", store = Persistence.new({ base_dir = state_dir }),
    queue_config = { review_policy = "after_each" }, review_history_limit = 2, execute = function() end,
  })
  for index = 1, 4 do
    local task = queue_task("history-" .. index)
    task.status = index == 1 and "needs_review" or "completed"
    task.result = { change_record = { kind = "filesystem", root = "/tmp", files = {} } }
    controller.queue.tasks[task.id] = task
    controller.queue.order[#controller.queue.order + 1] = task.id
  end
  equal(controller:prune_review_history(), 1)
  truthy(controller.queue:get("history-1"))
  equal(controller.queue:get("history-2"), nil)
  truthy(controller.queue:get("history-3")); truthy(controller.queue:get("history-4"))
  vim.fn.delete(state_dir, "rf")
end)

test("accepted runs consume only the contexts they used", function()
  local Anchor = require("acp_nvim.tasks.anchor")
  local Controller = require("acp_nvim.tasks.controller")
  local Persistence = require("acp_nvim.persistence")
  local Review = require("acp_nvim.review.manager")
  local state_dir, finish = vim.fn.tempname(), nil
  local bufnr, path = fixture_buffer({ "target", "future work" })
  local controller = Controller.new({
    root = vim.fs.dirname(path), store = Persistence.new({ base_dir = state_dir }),
    queue_config = { review_policy = "after_each" }, execute = function(_, done) finish = done end,
  })
  local context = controller:add_context(assert(Anchor.capture(bufnr, 0, 0, 0, 6, { label = " ACP context" })))
  local selection = assert(Anchor.capture(bufnr, 0, 0, 0, 6, { label = " ACP selection" }))
  local task = assert(controller:create({
    anchor = selection, anchors = { selection }, instruction = "Change it", provider = "fake", immediate = true,
    metadata = { primary_context = true, context_instructions = { "" } },
  }))
  local marks = vim.api.nvim_buf_get_extmarks(bufnr, Anchor.namespace, 0, -1, { details = true })
  equal(#marks, 1); equal(marks[1][4].virt_text[1][1], " ACP context")
  vim.api.nvim_buf_set_lines(bufnr, 0, 0, false, { "inserted before the context" })
  local future = controller:add_context(assert(Anchor.capture(bufnr, 2, 0, 2, 11, { label = " ACP context" })))
  finish(nil, { change_record = { kind = "filesystem", root = vim.fs.dirname(path), files = {} } })
  equal(task.status, "needs_review")
  marks = vim.api.nvim_buf_get_extmarks(bufnr, Anchor.namespace, 0, -1, { details = true })
  equal(#marks, 2)
  truthy(Review.new(controller):accept(task.id))
  marks = vim.api.nvim_buf_get_extmarks(bufnr, Anchor.namespace, 0, -1, { details = true })
  equal(#marks, 1); equal(marks[1][4].virt_text[1][1], " ACP context")
  equal(#controller.contexts, 1); equal(controller.contexts[1].id, future.id)
  equal(controller.contexts[1].id == context.id, false)
  truthy(controller:remove_context(future.id))
  equal(#vim.api.nvim_buf_get_extmarks(bufnr, Anchor.namespace, 0, -1, {}), 0)
  cleanup_buffer(bufnr, path); vim.fn.delete(state_dir, "rf")
end)

test("standalone run markers disappear after review", function()
  local Anchor = require("acp_nvim.tasks.anchor")
  local Controller = require("acp_nvim.tasks.controller")
  local Persistence = require("acp_nvim.persistence")
  local Review = require("acp_nvim.review.manager")
  local state_dir, finish = vim.fn.tempname(), nil
  local bufnr, path = fixture_buffer({ "target" })
  local controller = Controller.new({
    root = vim.fs.dirname(path), store = Persistence.new({ base_dir = state_dir }),
    queue_config = { review_policy = "after_each" }, execute = function(_, done) finish = done end,
  })
  local selection = assert(Anchor.capture(bufnr, 0, 0, 0, 6, { label = " ACP selection" }))
  local task = assert(controller:create({
    anchor = selection, anchors = { selection }, instruction = "Change it", provider = "fake", immediate = true,
  }))
  local marks = vim.api.nvim_buf_get_extmarks(bufnr, Anchor.namespace, 0, -1, { details = true })
  equal(#marks, 1); equal(marks[1][4].virt_text[1][1], " ACP running")
  finish(nil, { change_record = { kind = "filesystem", root = vim.fs.dirname(path), files = {} } })
  marks = vim.api.nvim_buf_get_extmarks(bufnr, Anchor.namespace, 0, -1, { details = true })
  equal(#marks, 1); equal(marks[1][4].virt_text[1][1], " ACP needs review")
  truthy(Review.new(controller):accept(task.id))
  equal(#vim.api.nvim_buf_get_extmarks(bufnr, Anchor.namespace, 0, -1, {}), 0)
  cleanup_buffer(bufnr, path); vim.fn.delete(state_dir, "rf")
end)

test("controller persists a context set without scheduling selections", function()
  local Anchor = require("acp_nvim.tasks.anchor")
  local Controller = require("acp_nvim.tasks.controller")
  local Persistence = require("acp_nvim.persistence")
  local state_dir = vim.fn.tempname()
  local store = Persistence.new({ base_dir = state_dir })
  local bufnr, path = fixture_buffer({ "before", "target", "after" })
  local root = vim.fs.dirname(path)
  local controller = Controller.new({
    root = root, store = store, queue_config = { failure_policy = "pause", review_policy = "none" }, execute = function() end,
  })
  local context = controller:add_context(assert(Anchor.capture(bufnr, 1, 0, 1, 6)), { instruction = "Update the target" })
  context.error = { start_line = 1, end_line = 1 }
  controller:touch()
  local restored = Controller.new({
    root = root, store = store, queue_config = { failure_policy = "pause", review_policy = "none" }, execute = function() end,
  })
  equal(#restored.contexts, 1); equal(restored.contexts[1].id, context.id)
  equal(restored.contexts[1].anchor.selected_text, "target")
  equal(restored.contexts[1].instruction, "Update the target")
  truthy(restored.contexts[1].anchor.extmark_id)
  equal(restored.contexts[1].status, "ready"); equal(restored.contexts[1].error, nil)
  equal(restored.queue.active_task_id, nil); equal(#restored.queue:list(), 0)
  cleanup_buffer(bufnr, path); vim.fn.delete(state_dir, "rf")
end)

test("controller creates exactly one harness task from all contexts", function()
  local Anchor = require("acp_nvim.tasks.anchor")
  local Controller = require("acp_nvim.tasks.controller")
  local Persistence = require("acp_nvim.persistence")
  local state_dir, executions = vim.fn.tempname(), {}
  local first_buf, first_path = fixture_buffer({ "one", "first target" })
  local second_buf, second_path = fixture_buffer({ "two", "second target" })
  local controller = Controller.new({
    root = vim.fs.dirname(first_path), store = Persistence.new({ base_dir = state_dir }),
    queue_config = { review_policy = "never", session_policy = "new" },
    execute = function(task, done) executions[#executions + 1] = task; done(nil, {}) end,
  })
  controller:add_context(assert(Anchor.capture(first_buf, 1, 0, 1, 12)), { instruction = "Change the first" })
  controller:add_context(assert(Anchor.capture(second_buf, 1, 0, 1, 13)), { instruction = "Change the second" })
  local task = assert(controller:create_harness({ instruction = "Update both together", provider = "fake", model = "fake-deep" }))
  equal(#executions, 1); equal(executions[1].id, task.id); equal(#task.anchors, 2)
  equal(task.instruction, "Update both together"); equal(task.model, "fake-deep"); equal(task.status, "completed")
  equal(#controller.contexts, 0)
  equal(task.metadata.context_instructions, { "Change the first", "Change the second" })
  local prompt = assert(require("acp_nvim.tasks.prompt").build(task))
  truthy(prompt:find("### Instruction for this context\nChange the first", 1, true))
  truthy(prompt:find("### Instruction for this context\nChange the second", 1, true))
  local restored = Controller.new({
    root = vim.fs.dirname(first_path), store = Persistence.new({ base_dir = state_dir }),
    queue_config = { review_policy = "never", session_policy = "new" }, execute = function() end,
  })
  equal(assert(restored.queue:get(task.id)).model, "fake-deep")
  cleanup_buffer(first_buf, first_path); cleanup_buffer(second_buf, second_path); vim.fn.delete(state_dir, "rf")
end)

test("legacy pending tasks migrate to context without sequential execution", function()
  local Anchor = require("acp_nvim.tasks.anchor")
  local Controller = require("acp_nvim.tasks.controller")
  local Model = require("acp_nvim.tasks.model")
  local Persistence = require("acp_nvim.persistence")
  local state_dir, store, executions = vim.fn.tempname(), nil, 0
  store = Persistence.new({ base_dir = state_dir })
  local bufnr, path = fixture_buffer({ "legacy target" })
  local anchor = assert(Anchor.capture(bufnr, 0, 0, 0, 13))
  local task = Model.new({ id = "legacy", project_root = vim.fs.dirname(path), anchor = Anchor.serializable(anchor), instruction = "old separate instruction", provider = "fake", status = "queued" })
  assert(store:save_tasks(vim.fs.dirname(path), { task }))
  assert(store:save_queue(vim.fs.dirname(path), { state = "idle", order = { "legacy" } }))
  local controller = Controller.new({
    root = vim.fs.dirname(path), store = store, queue_config = { review_policy = "never" },
    execute = function() executions = executions + 1 end,
  })
  equal(executions, 0); equal(#controller.queue:list(), 0); equal(#controller.contexts, 1)
  equal(controller.contexts[1].legacy_instruction, "old separate instruction")
  cleanup_buffer(bufnr, path); vim.fn.delete(state_dir, "rf")
end)

test("stale context blocks the combined harness run", function()
  local Anchor = require("acp_nvim.tasks.anchor")
  local Controller = require("acp_nvim.tasks.controller")
  local Persistence = require("acp_nvim.persistence")
  local state_dir, executed = vim.fn.tempname(), false
  local bufnr, path = fixture_buffer({ "disappearing target" })
  local controller = Controller.new({
    root = vim.fs.dirname(path), store = Persistence.new({ base_dir = state_dir }), queue_config = { review_policy = "never" },
    execute = function() executed = true end,
  })
  controller:add_context(assert(Anchor.capture(bufnr, 0, 0, 0, 19)))
  vim.api.nvim_buf_delete(bufnr, { force = true }); vim.fn.delete(path)
  local task, err = controller:create_harness({ instruction = "Change it", provider = "fake" })
  equal(task, nil); truthy(err:match("stale")); equal(executed, false); equal(controller.contexts[1].status, "stale")
  vim.fn.delete(state_dir, "rf")
end)

test("line range capture includes complete selected lines", function()
  local acp = require("acp_nvim")
  local bufnr, path = fixture_buffer({ "first", "second", "third" })
  local anchor = assert(acp.capture_range(bufnr, 1, 2))
  equal(anchor.selected_text, "first\nsecond")
  equal(anchor.start_line, 0); equal(anchor.end_line, 1); equal(anchor.end_col, 6)
  cleanup_buffer(bufnr, path)
end)

test("AcpAct can default to running its primary range with supporting context", function()
  local acp = require("acp_nvim")
  local Input = require("acp_nvim.ui.input")
  local bufnr, path = fixture_buffer({ "first", "second", "third" })
  local supporting = assert(require("acp_nvim.tasks.anchor").capture(bufnr, 2, 0, 2, 5))
  local captured, task_options = { { anchor = supporting } }, nil
  local fake = {
    contexts = captured,
    add_context = function(_, anchor)
      local context = { anchor = anchor }
      captured[#captured + 1] = context
      return context
    end,
    create = function(_, opts) task_options = opts; return { id = "immediate" } end,
  }
  local original_tasks, original_action = acp.tasks, acp.config.default_action
  acp.tasks = function() return fake end
  acp.config.default_action = "run"
  local ok, err = acp.act_range(bufnr, 1, 2)
  truthy(ok, err)
  equal(#captured, 1)
  equal(Input.active.action, "run")
  truthy(Input.active.opts.title:find(vim.fn.fnamemodify(path, ":t") .. ":1%-2"))
  Input.active.opts.on_submit("Change this range", "run", "fake")
  equal(task_options.instruction, "Change this range")
  equal(task_options.anchor.selected_text, "first\nsecond")
  equal(#task_options.anchors, 2)
  equal(task_options.anchors[1].selected_text, "first\nsecond")
  equal(task_options.anchors[2].selected_text, "third")
  truthy(task_options.metadata.primary_context)
  vim.api.nvim_set_current_win(Input.active.win)
  vim.cmd("stopinsert")
  vim.api.nvim_feedkeys("q", "x", false)
  truthy(vim.wait(100, function() return Input.active == nil end), "instruction input did not close")
  acp.tasks = original_tasks
  acp.config.default_action = original_action
  cleanup_buffer(bufnr, path)
end)

test("AcpAct defaults to context mode and stores its range without creating a task", function()
  local acp = require("acp_nvim")
  local Input = require("acp_nvim.ui.input")
  local bufnr, path = fixture_buffer({ "context only" })
  local captured, created = {}, false
  local fake = {
    contexts = captured,
    add_context = function(_, anchor, opts)
      captured[#captured + 1] = { anchor = anchor, instruction = opts and opts.instruction }
      return captured[#captured]
    end,
    create = function() created = true end,
  }
  local original_tasks = acp.tasks
  acp.tasks = function() return fake end
  truthy(acp.act_range(bufnr, 1, 1))
  equal(Input.active.action, "context")
  vim.api.nvim_buf_set_lines(Input.active.buf, 0, -1, false, { "Add comments for this selection" })
  vim.cmd("stopinsert")
  vim.cmd("wq")
  wait_for(function() return #captured == 1 end, "context was not stored")
  equal(#captured, 1)
  equal(captured[1].anchor.selected_text, "context only")
  equal(captured[1].instruction, "Add comments for this selection")
  equal(created, false)
  equal(Input.active, nil)
  acp.tasks = original_tasks
  cleanup_buffer(bufnr, path)
end)

test("AcpQueue marks context without opening an instruction editor", function()
  local acp = require("acp_nvim")
  local Input = require("acp_nvim.ui.input")
  local bufnr, path = fixture_buffer({ "selected for context" })
  local captured = {}
  local fake = { contexts = captured, add_context = function(_, anchor) captured[#captured + 1] = { anchor = anchor } end }
  local original_tasks = acp.tasks
  acp.tasks = function() return fake end
  Input.active = nil
  local ok, err = acp.queue_range(bufnr, 1, 1)
  acp.tasks = original_tasks
  truthy(ok, err); equal(#captured, 1); equal(captured[1].anchor.selected_text, "selected for context")
  equal(Input.active, nil)
  cleanup_buffer(bufnr, path)
end)

test("queue load retains tasks when queue ordering state is missing", function()
  local Queue = require("acp_nvim.tasks.queue")
  local queue = Queue.new({ executor = function() end })
  local one, two = queue_task("one"), queue_task("two")
  one.status, two.status = "queued", "queued"
  queue:load({ one, two }, { state = "paused", order = {} })
  equal(queue.order, { "one", "two" })
end)

test("context UI renders line-preserving code boxes for selected ranges", function()
  local Controller = require("acp_nvim.tasks.controller")
  local Persistence = require("acp_nvim.persistence")
  local QueueUi = require("acp_nvim.ui.queue")
  local state_dir = vim.fn.tempname()
  local controller = Controller.new({
    root = "/tmp/project", store = Persistence.new({ base_dir = state_dir }),
    queue_config = { failure_policy = "pause", review_policy = "none" }, execute = function() end,
  })
  local bufnr, path = fixture_buffer({ "before", "first selected", "second selected", "after" })
  local context = controller:add_context(
    assert(require("acp_nvim.tasks.anchor").capture(bufnr, 1, 0, 2, 15)),
    { instruction = "Add comments\nKeep them concise" }
  )
  context.error = { start_line = 1, end_line = 2 }
  local buf = QueueUi.open(controller, {})
  local rendered = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
  truthy(rendered:match("ACP Harness Context")); truthy(rendered:match("selected: 1"))
  truthy(rendered:match("┌─ selected code", 1, true))
  truthy(rendered:match("2 │ first selected", 1, true))
  truthy(rendered:match("3 │ second selected", 1, true))
  truthy(rendered:match("instruction:\n      Add comments\n      Keep them concise", 1, true))
  truthy(rendered:match("error: {", 1, true))
  local context_highlights = vim.api.nvim_buf_get_extmarks(buf, QueueUi.namespace, 0, -1, { details = true })
  truthy(#context_highlights > 4)
  local context_groups = {}; for _, mark in ipairs(context_highlights) do context_groups[mark[4].hl_group] = true end
  truthy(context_groups.AcpTitle); truthy(context_groups.AcpInstruction); truthy(context_groups.AcpLineNumber)
  equal(rendered:match("first selected second selected", 1, true), nil)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do vim.api.nvim_win_close(win, true) end
  if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
  QueueUi.buffer, QueueUi.window = nil, nil
  cleanup_buffer(bufnr, path); vim.fn.delete(state_dir, "rf")
end)

test("context UI shows the latest failed run and its error", function()
  local Anchor = require("acp_nvim.tasks.anchor")
  local Controller = require("acp_nvim.tasks.controller")
  local Persistence = require("acp_nvim.persistence")
  local QueueUi = require("acp_nvim.ui.queue")
  local state_dir = vim.fn.tempname()
  local bufnr, path = fixture_buffer({ "target" })
  local controller = Controller.new({
    root = vim.fs.dirname(path), store = Persistence.new({ base_dir = state_dir }),
    queue_config = { failure_policy = "pause", review_policy = "after_each" },
    execute = function(_, done) done("cannot capture project baseline") end,
  })
  controller:add_context(assert(Anchor.capture(bufnr, 0, 0, 0, 6, { label = " ACP context" })))
  local task = assert(controller:create_harness({ instruction = "Change it", provider = "fake" }))
  equal(task.status, "failed")
  local view = QueueUi.open(controller, {})
  local rendered = table.concat(vim.api.nvim_buf_get_lines(view, 0, -1, false), "\n")
  truthy(rendered:find("selected: 1 · harness: failed", 1, true))
  truthy(rendered:find("Last run: [failed] Change it · agent: fake · model: default · session: not started", 1, true))
  truthy(rendered:find("error: cannot capture project baseline", 1, true))
  local groups = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(view, QueueUi.namespace, 0, -1, { details = true })) do
    groups[mark[4].hl_group] = true
  end
  truthy(groups.AcpError)
  for _, win in ipairs(vim.fn.win_findbuf(view)) do vim.api.nvim_win_close(win, true) end
  if vim.api.nvim_buf_is_valid(view) then vim.api.nvim_buf_delete(view, { force = true }) end
  QueueUi.buffer, QueueUi.window = nil, nil
  cleanup_buffer(bufnr, path); vim.fn.delete(state_dir, "rf")
end)

test("context UI reuses its named buffer after a Lua module reload", function()
  local Controller = require("acp_nvim.tasks.controller")
  local Persistence = require("acp_nvim.persistence")
  local module_name = "acp_nvim.ui.queue"
  local QueueUi = require(module_name)
  local state_dir = vim.fn.tempname()
  local controller = Controller.new({
    root = "/tmp/project", store = Persistence.new({ base_dir = state_dir }),
    queue_config = { review_policy = "never" }, execute = function() end,
  })
  local original = QueueUi.open(controller, {})
  package.loaded[module_name] = nil
  local Reloaded = require(module_name)
  local reused = Reloaded.open(controller, {})
  equal(reused, original)
  equal(vim.api.nvim_buf_get_name(reused), "acp://context")
  for _, win in ipairs(vim.fn.win_findbuf(reused)) do vim.api.nvim_win_close(win, true) end
  if vim.api.nvim_buf_is_valid(reused) then vim.api.nvim_buf_delete(reused, { force = true }) end
  QueueUi.buffer, QueueUi.window = nil, nil
  Reloaded.buffer, Reloaded.window = nil, nil
  vim.fn.delete(state_dir, "rf")
end)

test("context deletion is immediate and does not open a confirmation", function()
  local Actions = require("acp_nvim.tasks.actions")
  local Anchor = require("acp_nvim.tasks.anchor")
  local Controller = require("acp_nvim.tasks.controller")
  local Persistence = require("acp_nvim.persistence")
  local QueueUi = require("acp_nvim.ui.queue")
  local state_dir = vim.fn.tempname()
  local bufnr, path = fixture_buffer({ "remove me" })
  local controller = Controller.new({
    root = vim.fs.dirname(path), store = Persistence.new({ base_dir = state_dir }),
    queue_config = { review_policy = "never" }, execute = function() end,
  })
  local context = controller:add_context(assert(Anchor.capture(bufnr, 0, 0, 0, 9)))
  local selected = false
  local original_select = vim.ui.select
  vim.ui.select = function() selected = true end
  local view = Actions.open({ tasks = function() return controller end, transcript = function() end }, function() end)
  local context_line
  for index, line in ipairs(vim.api.nvim_buf_get_lines(view, 0, -1, false)) do
    if line:match("^1%. %[") then context_line = index; break end
  end
  truthy(context_line, "context row was not rendered")
  vim.api.nvim_set_current_win(vim.fn.win_findbuf(view)[1])
  vim.api.nvim_win_set_cursor(0, { context_line, 0 })
  vim.api.nvim_feedkeys("d", "x", false)
  truthy(vim.wait(100, function() return #controller.contexts == 0 end), "context was not deleted")
  vim.ui.select = original_select
  equal(#controller.contexts, 0)
  equal(selected, false)
  for _, win in ipairs(vim.fn.win_findbuf(view)) do vim.api.nvim_win_close(win, true) end
  if vim.api.nvim_buf_is_valid(view) then vim.api.nvim_buf_delete(view, { force = true }) end
  QueueUi.buffer, QueueUi.window = nil, nil
  cleanup_buffer(bufnr, path); vim.fn.delete(state_dir, "rf")
end)

test("task and queue commands are registered", function()
  require("acp_nvim.commands").setup()
  for _, name in ipairs({
    "AcpAct", "AcpQueue", "AcpQueueOpen", "AcpQueueStart", "AcpQueuePause",
    "AcpQueueResume", "AcpQueueClear", "AcpTaskCancel", "AcpTaskRetry", "AcpSessions",
    "AcpContext", "AcpContextOpen", "AcpContextClear", "AcpRun",
    "AcpSessionNew", "AcpSessionLoad", "AcpSessionResume", "AcpSessionDeleteLocal",
  }) do equal(vim.fn.exists(":" .. name), 2, name .. " was not registered") end
end)

test("configured review mapping opens the latest review", function()
  local acp = require("acp_nvim")
  local original = acp.config
  acp.config = { mappings = { review = "<leader>zv" } }
  acp.apply_mappings()
  local mapping = vim.fn.maparg("<leader>zv", "n", false, true)
  equal(mapping.rhs, "<Cmd>AcpReview<CR>")
  vim.keymap.del("n", "<leader>zv")
  acp.config = original
end)

local function new_connection(on_event)
  local Connection = require("acp_nvim.transport.connection")
  return Connection.new({
    agent_name = "fake",
    command = { vim.v.progpath, "--clean", "--headless", "-l", root .. "/tests/fixtures/fake_acp_server.lua" },
    cwd = root,
    timeout = 1000,
    on_event = on_event,
  })
end

test("session list load and resume follow negotiated capabilities", function()
  local Index = require("acp_nvim.sessions.index")
  local Manager = require("acp_nvim.sessions.manager")
  local Persistence = require("acp_nvim.persistence")
  local Transcript = require("acp_nvim.sessions.transcript")
  local state_dir = vim.fn.tempname()
  local transcript, manager = Transcript.new(), nil
  local connection = new_connection(function(kind, data)
    if kind == "session_update" and manager then manager:handle_update(data) end
  end)
  local initialized = false
  connection:start(function(err) equal(err, nil); initialized = true end)
  wait_for(function() return initialized end)
  manager = Manager.new(connection, transcript, { provider = "fake", index = Index.new(Persistence.new({ base_dir = state_dir })) })
  local listed
  truthy(manager:list({ cwd = root }, function(err, sessions) equal(err, nil); listed = sessions end))
  wait_for(function() return listed ~= nil end)
  equal(#listed, 1); equal(listed[1].session_id, "listed-session")
  local loaded
  truthy(manager:load("listed-session", root, function(err, session) equal(err, nil); loaded = session end))
  wait_for(function() return loaded ~= nil end)
  equal(#transcript:events_for("listed-session"), 2)
  equal(#assert(manager:model_options()), 2)
  local resumed
  truthy(manager:resume("listed-session", root, function(err, session) equal(err, nil); resumed = session end))
  wait_for(function() return resumed ~= nil end)
  equal(#transcript:events_for("listed-session"), 2)
  equal(#assert(manager:model_options()), 2)
  connection:stop(100); wait_for(function() return connection.process_state == "stopped" end)
  vim.fn.delete(state_dir, "rf")
end)

test("sessions discover and set the agent-provided model config option", function()
  local Manager = require("acp_nvim.sessions.manager")
  local Transcript = require("acp_nvim.sessions.transcript")
  local connection = new_connection()
  local initialized = false
  truthy(connection:start(function(err) equal(err, nil); initialized = true end))
  wait_for(function() return initialized end)
  local manager = Manager.new(connection, Transcript.new())
  local created
  truthy(manager:create(root, function(err, session) equal(err, nil); created = session end))
  wait_for(function() return created ~= nil end)
  local models = assert(manager:model_options())
  equal(models, {
    { value = "fake-fast", name = "Fake Fast", description = "Fast fixture model", current = true },
    { value = "fake-deep", name = "Fake Deep", description = "Deep fixture model", current = false },
  })
  local selected
  truthy(manager:set_model("fake-deep", function(err) equal(err, nil); selected = true end))
  wait_for(function() return selected end)
  equal(assert(manager:model_options())[2].current, true)
  local ok, err = manager:set_model("missing")
  equal(ok, nil); truthy(err:find('does not offer model "missing"', 1, true))
  truthy(connection:stop(100)); wait_for(function() return connection.process_state == "stopped" end)
end)

test("model picker uses the active session's advertised models", function()
  local acp = require("acp_nvim")
  local Manager = require("acp_nvim.sessions.manager")
  local connection = new_connection()
  local initialized = false
  truthy(connection:start(function(err) equal(err, nil); initialized = true end))
  wait_for(function() return initialized end)
  acp.state.connection = connection
  acp.state.sessions = Manager.new(connection, acp.state.transcript)
  local created
  truthy(acp.state.sessions:create(root, function(err, session) equal(err, nil); created = session end))
  wait_for(function() return created ~= nil end)
  local original_select = vim.ui.select
  vim.ui.select = function(items, opts, callback)
    equal(opts.prompt, "ACP model")
    equal(#items, 2)
    callback(items[2])
  end
  local selected
  acp.select_model("fake", root, function(err, model) equal(err, nil); selected = model end)
  wait_for(function() return selected ~= nil end)
  equal(selected, { value = "fake-deep", name = "Fake Deep" })
  vim.ui.select = original_select
  truthy(connection:stop(100)); wait_for(function() return connection.process_state == "stopped" end)
  acp.state.connection, acp.state.sessions = nil, nil
end)

test("anchored task executes through a fake ACP session", function()
  local acp = require("acp_nvim")
  local Anchor = require("acp_nvim.tasks.anchor")
  local Manager = require("acp_nvim.sessions.manager")
  local Model = require("acp_nvim.tasks.model")
  local connection = new_connection(function(kind, data)
    if kind == "session_update" and acp.state.sessions then acp.state.sessions:handle_update(data) end
  end)
  local initialized = false
  truthy(connection:start(function(err) equal(err, nil); initialized = true end))
  wait_for(function() return initialized end)
  acp.state.connection = connection
  acp.state.sessions = Manager.new(connection, acp.state.transcript)
  local bufnr, path = fixture_buffer({ "local target = true", "return target" })
  local task = Model.new({
    project_root = vim.fs.dirname(path), anchor = assert(Anchor.capture(bufnr, 0, 0, 0, 19)),
    instruction = "Rename the target clearly", provider = "fake", model = "fake-deep", metadata = {},
  })
  local completed, execution_error, result = false
  acp.execute_task(task, function(err, value) execution_error, result, completed = err, value, true end)
  wait_for(function() return completed end, "task execution did not complete")
  equal(execution_error, nil); equal(result.prompt_result.stopReason, "end_turn")
  equal(result.prompt_result.model, "fake-deep")
  equal(task.session_id, "fake-session-1")
  truthy(connection:stop(100)); wait_for(function() return connection.process_state == "stopped" end)
  acp.state.connection, acp.state.sessions = nil, nil
  cleanup_buffer(bufnr, path)
end)

test("multiple selected contexts execute as one fake ACP prompt", function()
  local acp = require("acp_nvim")
  local Anchor = require("acp_nvim.tasks.anchor")
  local Manager = require("acp_nvim.sessions.manager")
  local Model = require("acp_nvim.tasks.model")
  local connection = new_connection(function(kind, data)
    if kind == "session_update" and acp.state.sessions then acp.state.sessions:handle_update(data) end
  end)
  local initialized = false
  truthy(connection:start(function(err) equal(err, nil); initialized = true end)); wait_for(function() return initialized end)
  acp.state.connection = connection; acp.state.sessions = Manager.new(connection, acp.state.transcript)
  local first_buf, first_path = fixture_buffer({ "first harness context" })
  local second_buf, second_path = fixture_buffer({ "second harness context" })
  local first = assert(Anchor.capture(first_buf, 0, 0, 0, 21))
  local second = assert(Anchor.capture(second_buf, 0, 0, 0, 22))
  local task = Model.new({
    project_root = vim.fs.dirname(first_path), anchor = first, anchors = { first, second },
    instruction = "one combined harness instruction", provider = "fake",
  })
  local completed, execution_error = false
  acp.execute_task(task, function(err) execution_error, completed = err, true end)
  wait_for(function() return completed end); equal(execution_error, nil)
  local combined = vim.iter(acp.state.transcript.entries):find(function(entry)
    return entry.kind == "user" and entry.text and entry.text:find("one combined harness instruction", 1, true)
  end)
  truthy(combined); truthy(combined.text:find("first harness context", 1, true)); truthy(combined.text:find("second harness context", 1, true))
  truthy(connection:stop(100)); wait_for(function() return connection.process_state == "stopped" end)
  acp.state.connection, acp.state.sessions = nil, nil
  cleanup_buffer(first_buf, first_path); cleanup_buffer(second_buf, second_path)
end)

test("process exit cleans up connection state and pending requests", function()
  local exited = false
  local connection = new_connection(function(kind) if kind == "exit" then exited = true end end)
  local initialized = false
  truthy(connection:start(function(err) equal(err, nil); initialized = true end))
  wait_for(function() return initialized end, "connection did not initialize")
  connection.rpc:request("never/responds", {}, { timeout = 0 }, function() end)
  connection:notify("test/exit", {})
  wait_for(function() return exited end, "fake process did not exit")
  equal(connection.process_state, "stopped")
  equal(connection.initialization_state, "uninitialized")
  equal(next(connection.rpc.pending), nil)
end)

test("session state transitions through prompt and cancellation", function()
  local Transcript = require("acp_nvim.sessions.transcript")
  local Manager = require("acp_nvim.sessions.manager")
  local transcript = Transcript.new()
  local manager
  local connection = new_connection(function(kind, data)
    if kind == "session_update" and manager then manager:handle_update(data) end
  end)
  local initialized = false
  truthy(connection:start(function(err) equal(err, nil); initialized = true end))
  wait_for(function() return initialized end)
  manager = Manager.new(connection, transcript)
  local created = false
  manager:create(root, function(err) equal(err, nil); created = true end)
  wait_for(function() return created end)
  equal(manager:active().status, "ready")
  local completed = false
  manager:prompt("hello", function(err, result) equal(err, nil); equal(result.stopReason, "end_turn"); completed = true end)
  equal(manager:active().status, "prompting")
  wait_for(function() return completed end)
  equal(manager:active().status, "ready")
  truthy(vim.iter(transcript.entries):any(function(entry) return entry.kind == "agent" and entry.text == "stream: hello" end))
  manager:prompt("wait", function(err, result) equal(err, nil); equal(result.stopReason, "cancelled"); completed = "cancelled" end)
  wait_for(function() return manager:active().status == "prompting" end)
  truthy(manager:cancel()); equal(manager:active().status, "cancelling")
  wait_for(function() return completed == "cancelled" end)
  equal(manager:active().status, "ready"); equal(manager:active().stop_reason, "cancelled")
  truthy(connection:stop(100))
  wait_for(function() return connection.process_state == "stopped" end)
end)

test("connection can stop and restart", function()
  local connection = new_connection()
  local starts = 0
  truthy(connection:start(function(err) equal(err, nil); starts = starts + 1 end))
  wait_for(function() return starts == 1 end)
  truthy(connection:stop(100))
  wait_for(function() return connection.process_state == "stopped" end)
  truthy(connection:start(function(err) equal(err, nil); starts = starts + 1 end))
  wait_for(function() return starts == 2 end)
  equal(connection.initialization_state, "initialized")
  truthy(connection:stop(100))
  wait_for(function() return connection.process_state == "stopped" end)
end)

test("configuration accepts all review policies", function()
  local Config = require("acp_nvim.config")
  for _, policy in ipairs({ "after_each", "after_queue", "never" }) do
    local value, err = Config.resolve({ queue = { review_policy = policy } })
    truthy(value, err); equal(value.queue.review_policy, policy)
  end
  local legacy = assert(Config.resolve({ queue = { session_policy = "new_per_task" } }))
  equal(legacy.queue.session_policy, "new")
end)

test("after-queue compatibility policy does not pause the single run", function()
  local Queue = require("acp_nvim.tasks.queue")
  local started = {}
  local queue = Queue.new({ review_policy = "after_queue", executor = function(task, done) started[#started + 1] = task.id; done(nil, {}) end })
  queue:add(queue_task("review-one")); queue:start()
  equal(started, { "review-one" }); equal(queue.state, "idle")
  equal(queue:get("review-one").status, "needs_review")
end)

test("never review policy completes without pausing", function()
  local Queue = require("acp_nvim.tasks.queue")
  local queue = Queue.new({ review_policy = "never", executor = function(_, done) done(nil, {}) end })
  queue:add(queue_task("no-review")); queue:start()
  equal(queue:get("no-review").status, "completed"); equal(queue.state, "idle")
end)

test("reported files are compared with authoritative changes", function()
  local Reported = require("acp_nvim.review.reported")
  local reported = Reported.extract({
    { kind = "agent", text = "Tests passed with pnpm test.\nWarning: inspect output." },
    { kind = "tool", raw = { locations = { { path = "/tmp/project/reported.lua" } } } },
  }, "/tmp/project")
  local differences = Reported.compare(reported, { files = { { path = "actual.lua", status = "M" } } })
  equal(differences.reported_not_detected, { "reported.lua" })
  equal(differences.detected_not_reported, { "actual.lua" })
  truthy(reported.tests[1]:match("pnpm test")); truthy(reported.warnings[1]:match("Warning"))
end)

local function git_fixture()
  local directory = vim.fn.tempname(); vim.fn.mkdir(directory, "p")
  local function git(args)
    local command = { "git", "-C", directory }; vim.list_extend(command, args)
    local result = vim.system(command, { text = true }):wait()
    truthy(result.code == 0, result.stderr); return vim.trim(result.stdout or "")
  end
  git({ "init", "-q" }); git({ "config", "user.email", "tests@example.invalid" }); git({ "config", "user.name", "ACP Tests" })
  vim.fn.writefile({ "original" }, directory .. "/target.txt")
  git({ "add", "target.txt" }); git({ "commit", "-qm", "initial" })
  return directory, git
end

local function capture_changes(root, relevant)
  local Tracker, baseline = require("acp_nvim.review.change_tracker"), nil
  Tracker.capture(root, relevant or {}, function(value) baseline = value end)
  wait_for(function() return baseline ~= nil end, "change baseline was not captured")
  return Tracker, baseline
end

local function finish_changes(Tracker, baseline)
  local record
  Tracker.finish(baseline, function(value) record = value end)
  wait_for(function() return record ~= nil end, "change record was not calculated")
  return record
end

test("change tracking supports Git repositories without an initial commit", function()
  local directory = vim.fn.tempname(); vim.fn.mkdir(directory, "p")
  local initialized = vim.system({ "git", "-C", directory, "init", "-q" }, { text = true }):wait()
  equal(initialized.code, 0, initialized.stderr)
  vim.fn.writefile({ "before" }, directory .. "/target.txt")
  local Tracker, baseline = capture_changes(directory, { directory .. "/target.txt" })
  equal(baseline.kind, "filesystem"); equal(baseline.git_unborn, true)
  vim.fn.writefile({ "after" }, directory .. "/target.txt")
  local record = finish_changes(Tracker, baseline)
  equal(record.kind, "filesystem"); equal(record.files, { { path = "target.txt", status = "M" } })
  vim.fn.delete(directory, "rf")
end)

test("Git change tracking detects files and safely reverses its task patch", function()
  local directory = git_fixture()
  local Tracker, baseline = capture_changes(directory, { directory .. "/target.txt" })
  vim.fn.writefile({ "task output" }, directory .. "/target.txt")
  vim.fn.writefile({ "created" }, directory .. "/new.txt")
  local record = finish_changes(Tracker, baseline)
  local statuses = {}; for _, item in ipairs(record.files) do statuses[item.path] = item.status end
  equal(statuses["target.txt"], "M"); equal(statuses["new.txt"], "A")
  local completed, revert_error = false
  Tracker.revert(record, function(err) revert_error, completed = err, true end)
  wait_for(function() return completed end, "revert did not finish")
  equal(revert_error, nil); equal(vim.fn.readfile(directory .. "/target.txt"), { "original" })
  equal(vim.uv.fs_stat(directory .. "/new.txt"), nil)
  vim.fn.delete(directory, "rf")
end)

test("safe reversal preserves pre-existing dirty worktree content", function()
  local directory = git_fixture()
  vim.fn.writefile({ "user change" }, directory .. "/target.txt")
  local Tracker, baseline = capture_changes(directory)
  vim.fn.writefile({ "task output" }, directory .. "/target.txt")
  local record = finish_changes(Tracker, baseline)
  equal(record.overlap, { "target.txt" })
  local completed, revert_error = false
  Tracker.revert(record, function(err) revert_error, completed = err, true end)
  wait_for(function() return completed end)
  equal(revert_error, nil); equal(vim.fn.readfile(directory .. "/target.txt"), { "user change" })
  vim.fn.delete(directory, "rf")
end)

test("safe reversal handles an untracked-only task change", function()
  local directory = git_fixture()
  local Tracker, baseline = capture_changes(directory)
  vim.fn.writefile({ "new task file" }, directory .. "/only-untracked.txt")
  local record = finish_changes(Tracker, baseline)
  equal(record.patch, "")
  local completed, revert_error = false
  Tracker.revert(record, function(err) revert_error, completed = err, true end)
  wait_for(function() return completed end)
  equal(revert_error, nil); equal(vim.uv.fs_stat(directory .. "/only-untracked.txt"), nil)
  vim.fn.delete(directory, "rf")
end)

test("safe reversal refuses later file changes", function()
  local directory = git_fixture()
  local Tracker, baseline = capture_changes(directory)
  vim.fn.writefile({ "task output" }, directory .. "/target.txt")
  local record = finish_changes(Tracker, baseline)
  vim.fn.writefile({ "later user edit" }, directory .. "/target.txt")
  local completed, revert_error, conflicts = false
  Tracker.revert(record, function(err, values) revert_error, conflicts, completed = err, values, true end)
  wait_for(function() return completed end)
  truthy(revert_error:match("unsafe revert refused")); equal(conflicts, { "target.txt" })
  equal(vim.fn.readfile(directory .. "/target.txt"), { "later user edit" })
  vim.fn.delete(directory, "rf")
end)

test("change tracking reports loaded buffer and disk divergence", function()
  local directory = git_fixture()
  local bufnr = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(bufnr, directory .. "/target.txt")
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "original" })
  vim.bo[bufnr].modified = false
  local Tracker, baseline = capture_changes(directory)
  vim.fn.writefile({ "agent disk edit" }, directory .. "/target.txt")
  local record = finish_changes(Tracker, baseline)
  equal(record.buffer_conflicts, { "target.txt" })
  vim.api.nvim_buf_delete(bufnr, { force = true }); vim.fn.delete(directory, "rf")
end)

test("buffer reload refreshes unchanged loaded buffers and preserves unsaved ones", function()
  local Reloader = require("acp_nvim.review.buffer_reloader")
  local directory = vim.fn.tempname(); vim.fn.mkdir(directory, "p")
  local clean_path, dirty_path = directory .. "/clean.lua", directory .. "/dirty.lua"
  vim.fn.writefile({ "clean before" }, clean_path)
  vim.fn.writefile({ "dirty before" }, dirty_path)
  local clean = vim.fn.bufadd(clean_path); vim.fn.bufload(clean)
  local dirty = vim.fn.bufadd(dirty_path); vim.fn.bufload(dirty)
  local baseline = { buffers = {
    ["clean.lua"] = { bufnr = clean, changedtick = vim.api.nvim_buf_get_changedtick(clean), modified = false },
    ["dirty.lua"] = { bufnr = dirty, changedtick = vim.api.nvim_buf_get_changedtick(dirty), modified = false },
  } }
  vim.api.nvim_buf_set_lines(dirty, 0, -1, false, { "local unsaved" })
  vim.fn.writefile({ "clean after" }, clean_path)
  vim.fn.writefile({ "dirty after" }, dirty_path)
  local record = {
    root = directory,
    files = { { path = "clean.lua", status = "M" }, { path = "dirty.lua", status = "M" } },
    buffer_conflicts = { "clean.lua", "dirty.lua" },
  }
  local result = Reloader.reload(record, baseline)
  equal(result.reloaded, { "clean.lua" })
  equal(result.skipped, { { path = "dirty.lua", reason = "buffer has unsaved changes" } })
  equal(vim.api.nvim_buf_get_lines(clean, 0, -1, false), { "clean after" })
  equal(vim.api.nvim_buf_get_lines(dirty, 0, -1, false), { "local unsaved" })
  equal(record.buffer_conflicts, { "dirty.lua" })
  vim.api.nvim_buf_delete(clean, { force = true }); vim.api.nvim_buf_delete(dirty, { force = true })
  vim.fn.delete(directory, "rf")
end)

test("review commands are registered", function()
  require("acp_nvim.commands").setup()
  for _, name in ipairs({ "AcpReview", "AcpReviewTask", "AcpReviewQueue" }) do equal(vim.fn.exists(":" .. name), 2) end
end)

test("review decisions persist on the task model", function()
  local Model = require("acp_nvim.tasks.model")
  local Review = require("acp_nvim.review.manager")
  local task = queue_task("review-decision"); task.status = "needs_review"
  task.result = { change_record = { kind = "filesystem", root = "/tmp", files = {}, post_hashes = {} } }
  local touched, consumed = 0, 0
  local controller = {
    queue = { list = function() return { task } end, get = function(_, id) return id == task.id and task or nil end },
    consume_task_contexts = function(_, accepted, deferred)
      equal(accepted, task); equal(deferred, true); consumed = consumed + 1
    end,
    prune_review_history = function() touched = touched + 1 end,
  }
  truthy(Review.new(controller):accept(task.id))
  equal(task.status, "completed"); equal(task.review.decision, "accepted"); equal(touched, 1); equal(consumed, 1)
end)

test("needs-changes review decision does not create a queued run", function()
  local Review = require("acp_nvim.review.manager")
  local task = queue_task("review-needs-changes"); task.status = "needs_review"
  task.result = { change_record = { kind = "filesystem", root = "/tmp", files = {}, post_hashes = {} } }
  local controller = {
    queue = { list = function() return { task } end, get = function(_, id) return id == task.id and task or nil end },
    prune_review_history = function() end,
  }
  truthy(Review.new(controller):needs_changes(task.id))
  equal(task.status, "completed"); equal(task.review.decision, "needs_changes")
end)

test("review UI renders authoritative and reported differences", function()
  local ReviewUi = require("acp_nvim.ui.review")
  local task = queue_task("review-render")
  task.status, task.session_id = "needs_review", "session-1"
  task.result = {
    change_record = { kind = "git", root = "/tmp", head = "abc123", files = { { status = "M", path = "actual.lua" } }, overlap = {}, buffer_conflicts = {} },
    reported = { summary = "Updated the selection", tests = { "pnpm test passed" }, warnings = {} },
    discrepancies = { detected_not_reported = { "actual.lua" }, reported_not_detected = {} },
  }
  local buf = ReviewUi.open({}, { task }, {})
  local content = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
  truthy(content:match("ACP Change Review")); truthy(content:match("M actual.lua"))
  truthy(content:match("detected but not reported: actual.lua")); truthy(content:match("pnpm test passed"))
  local review_highlights = vim.api.nvim_buf_get_extmarks(buf, ReviewUi.namespace, 0, -1, { details = true })
  truthy(#review_highlights > 4)
  local review_groups = {}; for _, mark in ipairs(review_highlights) do review_groups[mark[4].hl_group] = true end
  truthy(review_groups.AcpTitle); truthy(review_groups.AcpPending); truthy(review_groups.AcpChanged)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do vim.api.nvim_win_close(win, true) end
  if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
  ReviewUi.buffer, ReviewUi.window = nil, nil
end)

io.stdout:write(("1..%d\n"):format(count))
if failures > 0 then
  io.stderr:write(("%d test(s) failed\n"):format(failures))
  vim.cmd("cquit 1")
end
vim.cmd("quit")

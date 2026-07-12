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
  local invalid, err = Config.resolve({ harness = "missing" })
  equal(invalid, nil); truthy(err:find("unknown harness", 1, true))
  invalid, err = Config.resolve({ permission_presentation = "hidden" })
  equal(invalid, nil); truthy(err:find("permission_presentation", 1, true))
end)

test("harness identifiers resolve to installed ACP executables", function()
  local Harnesses = require("acp_nvim.harnesses")
  equal(assert(Harnesses.get("opencode")).command, { "opencode", "acp" })
  equal(assert(Harnesses.get("codex")).command, { "codex-acp" })
  equal(assert(Harnesses.get("claudecode")).command, { "claude-agent-acp" })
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

io.stdout:write(("1..%d\n"):format(count))
if failures > 0 then vim.cmd("cquit " .. failures) end

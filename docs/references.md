# Research references

Research was refreshed on 2026-07-13. Implementation decisions should be
checked against the current ACP v1 specification and the installed harness
versions when behavior differs.

## Agent Client Protocol

Primary references:

- [ACP initialization](https://agentclientprotocol.com/protocol/v1/initialization)
- [ACP session setup](https://agentclientprotocol.com/protocol/v1/session-setup)
- [ACP session list](https://agentclientprotocol.com/protocol/v1/session-list)
- [ACP prompt turns](https://agentclientprotocol.com/protocol/v1/prompt-turn)
- [ACP content blocks](https://agentclientprotocol.com/protocol/v1/content)
- [ACP tool calls](https://agentclientprotocol.com/protocol/v1/tool-calls)
- [ACP cancellation](https://agentclientprotocol.com/protocol/v1/cancellation)
- [ACP session config options](https://agentclientprotocol.com/protocol/v1/session-config-options)
- [ACP transports](https://agentclientprotocol.com/protocol/v1/transports)
- [ACP schema](https://agentclientprotocol.com/protocol/v1/schema)

The current implementation follows these rules:

- Initialize before any session operation and reject unsupported protocol
  versions.
- Treat omitted capabilities as unsupported.
- Advertise no client filesystem, terminal, rich-content, or boolean-config
  capability until its complete client implementation exists.
- Use UTF-8 newline-delimited JSON-RPC over stdio. Stdout is protocol-only;
  stderr is separate diagnostic output.
- Handle partial stdout chunks, multiple messages per chunk, malformed lines,
  incoming requests, notifications, out-of-order responses, cancellation,
  timeouts, and peer exit with pending requests.
- `session/new`, `session/prompt`, `session/cancel`, and `session/update` are the
  baseline session surface. Listing, loading, and resuming are capability-gated.
- A prompt turn may contain multiple model/tool cycles and ends only when its
  request resolves with a stop reason.
- Normalize `session/update` events by their standard discriminant. Coalesce an
  unknown event kind into one concise status entry without storing or logging
  its raw payload.
- Merge streamed chunks by message identity. Merge tool-call updates by
  `toolCallId` instead of appending every update as a new transcript item.
- Render structured diff content only when supplied by the agent.
- Present exactly the permission choices supplied by the agent.
- Model selection uses session config options with semantic category `model`
  and `session/set_config_option` when available.
- The transcript reads the model ID from `currentValue` and context-window
  counts from `usage_update`. It also accepts optional `usage` counts from
  prompt responses as defined in the
  [unstable v1 schema](https://github.com/agentclientprotocol/agent-client-protocol/blob/main/schema/v1/schema.unstable.json).
  No extra client capabilities are advertised.
- Session listing uses opaque pagination cursors and is discovery-only. Loading
  or resuming is a separate operation.
- `session/list` parameters are optional. The current picker omits the
  optional `cwd` filter to show the harness-wide list and follows every opaque
  `nextCursor` until exhausted.

## Harness launch definitions

### OpenCode

Primary references:

- [OpenCode installation](https://opencode.ai/docs/#install)
- [OpenCode providers](https://opencode.ai/docs/providers/)
- [OpenCode models](https://opencode.ai/docs/models/)
- [OpenCode ACP support](https://opencode.ai/docs/acp/)

OpenCode's [CLI session commands](https://opencode.ai/docs/cli/#session) expose
`opencode session list` as the native all-session view. Its ACP endpoint likewise
returns the global session index when `session/list` omits `cwd`.

OpenCode ships a native ACP command:

```text
opencode acp
```

Its documented ACP integration includes built-in tools, permissions, configured
MCP servers, project instructions, formatters, and linters. Model identifiers
use OpenCode's provider/model form. Provider credentials added with `/connect`
are stored by OpenCode; `opencode auth list` verifies them. Providers that rely
on environment credentials instead inherit those variables from Neovim.

### Codex

Primary references:

- [agentclientprotocol/codex-acp](https://github.com/agentclientprotocol/codex-acp)
- [Codex adapter authentication methods](https://github.com/agentclientprotocol/codex-acp/blob/main/src/CodexAuthMethod.ts)
- [Codex adapter login command](https://github.com/agentclientprotocol/codex-acp/blob/main/src/login.ts)
- [Using Codex with a ChatGPT plan](https://help.openai.com/en/articles/11369540-using-codex-with-chatgpt)

Codex ACP is currently supplied by the official `@agentclientprotocol/codex-acp`
adapter. The installed package exposes this executable:

```text
codex-acp
```

The adapter bundles a compatible Codex dependency and supports model/config
selection, reasoning, plans, commands, file changes, permissions, terminal
output, usage, and other ACP events. The current release does not invoke a
package runner at runtime; users install the adapter executable before using the
`codex` harness identifier.

The adapter supports ChatGPT, API-key, and capability-gated custom-gateway
authentication. acp.nvim does not currently call ACP `authenticate` or
advertise the gateway auth capability. Users therefore authenticate ChatGPT in
advance with `codex-acp login`, or set `CODEX_API_KEY`/`OPENAI_API_KEY` together
with `DEFAULT_AUTH_REQUEST={"methodId":"api-key"}` in Neovim's inherited
environment. The adapter gives `CODEX_API_KEY` precedence.

### Deferred research: Claude Code

Primary reference:
[agentclientprotocol/claude-agent-acp](https://github.com/agentclientprotocol/claude-agent-acp).

Claude ACP is currently supplied by the official
`@agentclientprotocol/claude-agent-acp` adapter. The installed package exposes:

```text
claude-agent-acp
```

It uses the Claude Agent SDK and reports context mentions, images, tool calls,
permission requests, edit review, TODOs, terminals, slash commands, and client
MCP servers through ACP. Claude Code support is not implemented; this research
is retained for a later scope decision.

## Neovim Lua plugin conventions

Primary references:

- [Lua guide](https://neovim.io/doc/user/lua-guide.html)
- [`vim.system()`](https://neovim.io/doc/user/lua.html#vim.system())
- [Neovim API and extmarks](https://neovim.io/doc/user/api.html#api-extended-marks)
- [Health checks](https://neovim.io/doc/user/health.html)

The current implementation follows these conventions:

- Keep startup code in `plugin/` minimal and load implementation modules from
  `lua/` on demand with `require()`.
- `setup()` validates and stores configuration. It does not connect to a
  harness or open buffers.
- Use `vim.system()` with argument arrays for long-lived ACP subprocesses. Do
  not invoke a shell.
- Schedule Neovim API work from subprocess callbacks.
- Use a named augroup that is cleared during setup so reloading does not
  duplicate autocommands.
- Use `nvim_create_user_command()` for discoverable commands and
  `vim.keymap.set()` with descriptions for configurable mappings.
- Keep most actions buffer-local to context, dashboard, session, transcript,
  and permission views.
- Use scratch `nofile` or `acwrite` buffers for generated views and
  deterministic buffer rendering rather than deeply nested floating
  interfaces.
- Use one namespace for source-context extmarks. Extmarks track edits without
  creating undo states; explicit deletion owns their lifecycle.
- Use `vim.notify()` and `:messages` for runtime failures.
- Provide `lua/acp_nvim/health.lua` so `:checkhealth acp_nvim` verifies the
  Neovim version, configured harness executable, and Snacks presentation
  dependency.
- Do not block the UI thread. Tests may wait in headless Neovim, but production
  code remains callback/event driven.

The implementation targets Neovim 0.10 or newer because `vim.system()` is a
runtime requirement.

# acp.nvim

`acp.nvim` is an early Neovim client for coding agents that implement the [Agent Client Protocol (ACP)](https://agentclientprotocol.com/). This foundation release provides stdio transport, ACP connection/session lifecycle management, streamed updates, cancellation, and a minimal transcript. It is intentionally not a full chat UI.

## Requirements

- Neovim 0.10 or newer (`vim.system()` is required)
- One supported ACP agent for interactive use; tests use a bundled fake server
- `pnpm` to run the development test command

## Installation

With `lazy.nvim`:

```lua
{
  "your-name/acp.nvim",
  config = function()
    require("acp_nvim").setup()
  end,
}
```

## Configuration

Processes are started only by `:AcpStart`, never by `setup()`.

```lua
require("acp_nvim").setup({
  agents = {
    opencode = {
      command = { "opencode", "acp" },
    },
    codex = {
      command = {
        "npx",
        "-y",
        "@agentclientprotocol/codex-acp",
      },
    },
  },
  default_agent = "opencode",
  log_level = "warn",
})
```

Either command can be replaced with any ACP-compatible stdio command. Commands must be non-empty lists of non-empty strings. The configured default must name a configured agent.

## Supported agents

- OpenCode: `opencode acp`
- Codex: a configurable ACP-compatible command (the default uses `@agentclientprotocol/codex-acp`)

Claude Code is not supported yet.

## Commands

- `:AcpStart [agent]` starts the selected/default agent and creates a session in Neovim's current working directory.
- `:AcpPrompt` opens a prompt input and sends text to the active session.
- `:AcpTranscript` opens or focuses the scratch transcript.
- `:AcpCancel` requests cancellation of the active prompt.
- `:AcpStatus` reports connection, initialization, agent, session, and prompt state.
- `:AcpStop` gracefully closes stdin, then force-terminates the process if it does not exit.

## Tests

The test suite does not require OpenCode or Codex:

```sh
pnpm test
```

It covers stdio framing, partial and batched messages, JSON-RPC correlation and incoming requests, timeouts, malformed input recovery, process-exit cleanup, and session/prompt/cancellation transitions using a bundled fake ACP server.

## Current limitations

- Text prompts only; embedded resources, images, and audio are not sent.
- One active connection and one active local session at a time.
- Session browsing/loading/resuming and persistence are not exposed yet.
- No instruction queue, code-selection workflow, picker integration, or change-review UI yet.
- Filesystem and terminal client capabilities are deliberately not advertised or implemented.
- MCP server configuration is not exposed; sessions currently send an empty `mcpServers` list.
- The transcript is a read-only scratch buffer, not a chat composer.

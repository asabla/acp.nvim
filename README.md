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
  immediate_session_policy = "new",
  queue = {
    concurrency = 1,
    failure_policy = "pause",
    review_policy = "after_each",
    session_policy = "new_per_task",
  },
  -- No mappings are installed unless configured.
  mappings = {
    act = "<leader>aa",       -- Visual mode
    queue = "<leader>aq",     -- Visual mode
    open_queue = "<leader>ao",
    start_queue = "<leader>as",
    cancel_task = "<leader>ac",
  },
})
```

Either command can be replaced with any ACP-compatible stdio command. Commands must be non-empty lists of non-empty strings. The configured default must name a configured agent.

## Supported agents

- OpenCode: `opencode acp`
- Codex: a configurable ACP-compatible command (the default uses `@agentclientprotocol/codex-acp`)

Claude Code is not supported yet.

## Anchored code actions

Select one or more lines and run `:'<,'>AcpAct` to execute an instruction immediately, or `:'<,'>AcpQueue` to save it for sequential execution. Both commands open a multiline floating editor:

- `<C-s>` submits and runs the instruction.
- `<C-q>` submits it to the queue.
- `<C-a>` selects another configured agent in Normal mode.
- `<Esc>` or `q` cancels in Normal mode.

The title displays the selected agent. Immediate actions default to a new ACP session and remain in task history.

Ranges use 0-based, end-exclusive positions internally. Persisted anchors retain the selected text hash and nearby context. While a buffer is loaded, an extmark follows edits and adds unobtrusive end-of-line virtual text. After restart, restoration tries the original position, nearby exact matches, then full-file exact matches with context-based duplicate disambiguation. An unresolved anchor becomes `stale` and is never dispatched automatically.

Operator-pending functions are available for custom mappings:

```lua
vim.keymap.set("n", "<leader>aa", function()
  return require("acp_nvim").operator_act()
end, { expr = true, desc = "Act on code motion" })

vim.keymap.set("n", "<leader>aq", function()
  return require("acp_nvim").operator_queue()
end, { expr = true, desc = "Queue code motion" })
```

This enables workflows such as `<leader>aap` or `<leader>aq}` without imposing default mappings.

## Task queue

The queue is persistent and sequential. Only one editing task runs at a time. By default it pauses after a failure, stale anchor, unresolved permission request, or completed task awaiting review. With `review_policy = "after_each"`, mark the task reviewed using `x` in the queue buffer before the next task runs.

`:AcpQueueOpen` opens a normal scratch buffer showing task status, instruction, target range, agent, session, creation time, attempt count, dependency state, and errors. Buffer-local actions are:

| Key | Action |
| --- | --- |
| `s` / `p` | Start or resume / pause queue |
| `c` | Cancel active task |
| `r` | Retry selected task, preserving attempts |
| `d` | Delete selected task with confirmation |
| `K` / `J` | Move selected task up / down |
| `<CR>` | Jump to anchor |
| `e` / `gA` | Edit instruction / change agent |
| `R` | Re-anchor a task using a new line range |
| `x` | Mark a task reviewed and continue |
| `t` | Open transcript |

Dependencies are stored in the task model. Tasks whose dependencies are incomplete remain `blocked`.

## Commands

- `:AcpStart [agent]` starts the selected/default agent and creates a session in Neovim's current working directory.
- `:AcpPrompt` opens a prompt input and sends text to the active session.
- `:AcpTranscript` opens or focuses the scratch transcript.
- `:AcpCancel` requests cancellation of the active prompt.
- `:AcpStatus` reports connection, initialization, agent, session, and prompt state.
- `:AcpStop` gracefully closes stdin, then force-terminates the process if it does not exit.
- `:[range]AcpAct` captures a range and opens the anchored instruction editor.
- `:[range]AcpQueue` captures a range for the persistent queue.
- `:AcpQueueOpen` opens the queue buffer.
- `:AcpQueueStart`, `:AcpQueuePause`, and `:AcpQueueResume` control dispatch.
- `:AcpQueueClear` confirms before clearing pending tasks.
- `:AcpTaskCancel [id]` cancels the active or specified task.
- `:AcpTaskRetry [id]` retries the most recent eligible or specified task.

## Persistence and safety

Per-project state uses schema version `1` and is stored below:

```text
stdpath("state")/acp-nvim/projects/<project-hash>/tasks.json
stdpath("state")/acp-nvim/projects/<project-hash>/queues.json
```

Writes use temporary files plus atomic rename. Corrupt files are moved aside with a `.corrupt-<timestamp>` suffix. Older-schema files are backed up before migration is refused. Session-scoped permission decisions and environment variables are not persisted.

At execution start the task records Git HEAD, dirty status, a baseline diff hash, and the target buffer’s changedtick/modified state. If the target buffer changes while the task runs, the result is flagged as a possible conflict and requires review. The plugin never overwrites an unsaved buffer itself.

## Tests

The test suite does not require OpenCode or Codex:

```sh
pnpm test
```

It covers transport behavior, anchor capture/movement/restoration, persistence and corruption recovery, unsaved-buffer prompt construction, task transitions, sequential dispatch, pause/resume/failure/cancellation/retries/dependencies, deterministic queue rendering, and anchored execution through a bundled fake ACP server.

## Current limitations

- Text prompts only; embedded resources, images, and audio are not sent.
- One active ACP connection at a time; tasks may create multiple sessions on that connection.
- Session browsing/loading/resuming and persistence are not exposed yet.
- Review currently means an explicit queue acknowledgement; full diff review and safe rollback are not implemented.
- Re-anchoring currently accepts a replacement line range rather than an arbitrary characterwise visual selection.
- No parallel execution, worktree execution, task graph UI, or picker integration.
- Filesystem and terminal client capabilities are deliberately not advertised or implemented.
- MCP server configuration is not exposed; sessions currently send an empty `mcpServers` list.
- The transcript is a read-only scratch buffer, not a chat composer.

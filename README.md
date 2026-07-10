# acp.nvim

`acp.nvim` is an early Neovim client for code-oriented work with agents that implement the [Agent Client Protocol (ACP)](https://agentclientprotocol.com/). It provides anchored instructions, persistent sequential queues, session discovery, explicit permission decisions, streamed transcripts, and authoritative change review. It is intentionally not a general-purpose chat UI.

## Requirements

- Neovim 0.10 or newer (`vim.system()` is required)
- One supported ACP agent for interactive use; tests use a bundled fake server
- `pnpm` to run the development test command and the default Codex adapter command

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

`setup()` validates and stores configuration but never starts a process.

```lua
require("acp_nvim").setup({
  agents = {
    opencode = { command = { "opencode", "acp" } },
    codex = {
      command = { "pnpm", "dlx", "@agentclientprotocol/codex-acp" },
    },
  },
  default_agent = "opencode",
  log_level = "warn",
  immediate_session_policy = "new",
  transcript_cache = true,
  -- Optional: function(entries, callback, opts) ... end
  session_picker = false,
  queue = {
    concurrency = 1,
    failure_policy = "pause",
    review_policy = "after_each", -- "after_each", "after_queue", or "never"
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

Either agent command can be replaced with any ACP-compatible stdio command. Commands must be non-empty lists of non-empty strings.

Supported agents are OpenCode (`opencode acp`) and Codex through a configurable adapter (default: `pnpm dlx @agentclientprotocol/codex-acp`). Claude Code is not supported.

## Anchored code actions

Select one or more lines and run `:'<,'>AcpAct` to execute an instruction immediately, or `:'<,'>AcpQueue` to retain it for sequential execution. Both open a multiline floating editor:

- `<C-s>` submits and runs.
- `<C-q>` submits to the queue.
- `<C-a>` selects another configured agent in Normal mode.
- `<Esc>` or `q` cancels in Normal mode.

Positions are zero-based and end-exclusive internally. Loaded buffers use moving extmarks with unobtrusive virtual text. Persisted anchors retain selected text, a hash, and nearby context. Restoration tries the original position, nearby exact matches, then the full file with context-based duplicate disambiguation. An unresolved anchor becomes `stale` and is never dispatched automatically.

Operator-pending functions are available without default mappings:

```lua
vim.keymap.set("n", "<leader>aa", function()
  return require("acp_nvim").operator_act()
end, { expr = true, desc = "Act on code motion" })

vim.keymap.set("n", "<leader>aq", function()
  return require("acp_nvim").operator_queue()
end, { expr = true, desc = "Queue code motion" })
```

## Task queue

Only one editing task runs at a time. The persistent queue pauses after failures, stale anchors, unresolved permissions, and buffer conflicts. Review policies are:

- `after_each`: pause after every successful task until accepted.
- `after_queue`: run all eligible tasks, then leave their results awaiting review.
- `never`: complete without forcing review while retaining change records.

`:AcpQueueOpen` displays status, instruction, target, agent, session, time, attempts, dependencies, and errors. Its local keys are:

| Key | Action |
| --- | --- |
| `s` / `p` | Start or resume / pause queue |
| `c` | Cancel active task |
| `r` / `d` | Retry / delete selected task |
| `K` / `J` | Move task up / down |
| `<CR>` | Jump to anchor |
| `e` / `gA` | Edit instruction / change agent |
| `R` | Re-anchor a stale task |
| `x` | Accept reviewed changes and continue |
| `t` | Open transcript |

Dependencies are stored in the task model; incomplete dependencies remain `blocked`.

## Sessions

`:AcpSessions` uses `vim.ui.select()` and filters by current/all projects, provider, and title/session ID. Rows show provider, update time, project, title, ID, availability, and provider/local source. Capability-gated `session/list` results are merged with a provider-independent local index, so cached sessions remain searchable offline or when listing is unsupported.

Loading and resuming are different. `session/load` asks the provider to replay history and merges it with cached events without duplicates. `session/resume` reconnects without replay and appends future events. Each is sent only when advertised; otherwise the plugin explains the limitation and offers cached history where possible.

Set `transcript_cache = false` to disable new caches. For an optional installed picker, configure `session_picker = function(entries, callback, opts) ... end` and invoke `callback(entry)` with the selection. No picker is required. Provider-side session deletion is not attempted.

## Permissions

Permission requests open a buffer showing agent, session, tool, operation, proposed command, working directory, affected files, and rationale. Keys are `a` allow once, `s` allow for this session, `d` deny, `c` deny and cancel the task, and `t` open transcript.

Session decisions are memory-only and cleared when the session ends. Destructive or security-sensitive operations are never approved from remembered decisions. Provider-wide `allow_always` and `reject_always` options are never selected. Persisted permission history is bounded and omits commands, environments, and session approvals. Queue dispatch pauses while a permission is unresolved.

## Change review

At task start, Git projects record HEAD, staged/unstaged state, relevant untracked files, hashes, loaded buffers, and a worktree baseline containing pre-existing user changes. Completion compares repository state to that baseline to identify added, modified, deleted, staged/unstaged, overlapping, and buffer-divergent files. Agent-reported summaries, tests, warnings, and files are metadata only; discrepancies from actual changes are shown.

Use `:AcpReview`, `:AcpReviewTask [id]`, or `:AcpReviewQueue`. Review-buffer keys are:

| Key | Action |
| --- | --- |
| `a` / `n` | Accept / mark as needing changes |
| `r` | Attempt a verified safe revert |
| `o` / `d` | Open changed file / native diff |
| `]f` / `[f` | Next / previous changed file |
| `]h` / `[h` | Next / previous diff hunk |
| `t` | Open transcript |
| `R` / `f` | Rerun / create follow-up task |

A Git revert reverse-applies the retained task patch only when current hashes still match task output and loaded buffers do not diverge. It restores pre-existing dirty content rather than resetting to HEAD. Later edits, changed staging state, missing/oversized patch data, or buffer conflicts cause a clear refusal. The plugin never uses `git reset --hard`. Non-Git projects restore only bounded files whose hashes and retained contents can be verified.

## Commands

- `:AcpStart [agent]`, `:AcpStop`, `:AcpStatus`
- `:AcpPrompt`, `:AcpCancel`, `:AcpTranscript`
- `:[range]AcpAct`, `:[range]AcpQueue`
- `:AcpQueueOpen`, `:AcpQueueStart`, `:AcpQueuePause`, `:AcpQueueResume`, `:AcpQueueClear`
- `:AcpTaskCancel [id]`, `:AcpTaskRetry [id]`
- `:AcpSessions`, `:AcpSessionNew [agent]`, `:AcpSessionLoad`, `:AcpSessionResume`, `:AcpSessionDeleteLocal`
- `:AcpReview`, `:AcpReviewTask [id]`, `:AcpReviewQueue`

## Persistence and safety

Schema version `1` state is stored below `stdpath("state")/acp-nvim/`:

```text
projects/<project-hash>/tasks.json
projects/<project-hash>/queues.json
session_index.json
transcripts/<session-hash>.json
permissions.json
```

Writes use a temporary file and atomic rename. Corrupt files are moved aside; older-schema project files are backed up before an unsupported migration is refused. Task attempts, change records, retained safe patches, review decisions, session metadata, and optional transcripts survive restart. Unsaved buffers are never overwritten automatically.

## Tests

The suite requires neither real agent:

```sh
pnpm test
```

It covers transport/framing, anchors, persistence, unsaved-buffer prompts, queues, session discovery/load/resume, transcript restoration, permissions, Git baselines, dirty-worktree preservation, authoritative changes, buffer divergence, safe/unsafe reversal, review policies, metadata discrepancies, deterministic buffers, and fake-agent integration.

## Current limitations

- Text prompts only; no embedded resources, images, or audio.
- One active ACP connection and one editing task per working tree.
- Session features depend on advertised capabilities; local entries can become stale and provider-side deletion is unavailable.
- Permission requests require a one-shot provider option; permanent provider choices are deliberately ignored.
- Non-Git tracking is bounded to 200 files, eight directory levels, and 1 MiB per retained file; changes beyond that snapshot may not be detected or reversible.
- Git patches above 2 MiB are unavailable for automatic revert. A changed Git index causes revert refusal.
- Re-anchoring accepts replacement line numbers rather than arbitrary characterwise visual selection.
- No parallel execution, worktrees, automatic commits, task graph UI, global permission rules, or bundled picker.
- Filesystem and terminal client capabilities are deliberately not advertised.
- MCP server configuration is not exposed; sessions send an empty `mcpServers` list.
- The transcript is a read-only event view, not a chat composer.

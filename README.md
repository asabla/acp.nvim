# acp.nvim

`acp.nvim` is an early Neovim client for code-oriented work with agents that implement the [Agent Client Protocol (ACP)](https://agentclientprotocol.com/). It provides anchored context selection, one-shot harness runs, session discovery, explicit permission decisions, streamed transcripts, and authoritative change review. It is intentionally not a general-purpose chat UI.

## Requirements

- Neovim 0.10 or newer (`vim.system()` is required)
- One supported ACP agent for interactive use; tests use a bundled fake server
- `pnpm` to run the development test command and the default Codex adapter command

## Installation

The repository is currently intended to be loaded from a local checkout. With
`lazy.nvim`, add a plugin spec such as `lua/plugins/acp.lua`:

```lua
return {
  {
    dir = vim.fn.expand("~/code/private/acp.nvim"),
    name = "acp.nvim",
    event = "VeryLazy",
    config = function()
      require("acp_nvim").setup({
        default_agent = "opencode",
        mappings = {
          act = "<leader>xa",          -- Visual mode
          open_context = "<leader>xo",
          run = "<leader>xr",
          review = "<leader>xv",
          cancel_task = "<leader>xx",
        },
      })
    end,
  },
}
```

Adjust `dir` if the checkout lives elsewhere. Once the plugin is published,
replace `dir` and `name` with the GitHub repository spec, for example
`"OWNER/acp.nvim"`; the rest of the configuration can stay unchanged.

The `<leader>x` mappings above avoid taking over an existing `<leader>a` group.
They also work with `which-key.nvim` from their mapping descriptions; an
optional explicit group can be registered with:

```lua
require("which-key").add({ { "<leader>x", group = "ACP" } })
```

OpenCode must be installed separately for the default `opencode acp` command.
The Codex adapter additionally requires `pnpm` for the default command. Neither
agent is downloaded or started while Neovim loads this plugin.

## Configuration

`setup()` validates and stores configuration but never starts a process.

```lua
require("acp_nvim").setup({
  agents = {
    opencode = { command = { "opencode", "acp" } },
    codex = {
      command = { "pnpm", "dlx", "@agentclientprotocol/codex-acp" },
      model = "gpt-5.2",       -- optional default for this agent
    },
  },
  default_agent = "opencode",
  default_action = "context", -- "context" or "run" for :AcpAct
  log_level = "warn",
  immediate_session_policy = "new",
  reload_changed_buffers = false,
  transcript_cache = true,
  prompt = {
    scope = "selection",       -- "selection" (strict) or "related"
    extra_instructions = "",
    transform = false,         -- function(prompt, task, metadata) return prompt end
  },
  persistence = {
    project_state = false,     -- opt in to contexts/reviews across Neovim restarts
  },
  review = {
    max_history = 20,          -- settled records; pending reviews are never pruned
  },
  -- Optional: function(entries, callback, opts) ... end
  session_picker = false,
  queue = {
    review_policy = "after_each", -- "after_each", "after_queue" (non-blocking), or "never"
    session_policy = "new",       -- "new" or "current"
  },
  -- No mappings are installed unless configured.
  mappings = {
    act = "<leader>aa",       -- Visual mode
    open_context = "<leader>ao",
    run = "<leader>as",
    review = "<leader>av",
    cancel_task = "<leader>ac",
  },
})
```

Either agent command can be replaced with any ACP-compatible stdio command. Commands must be non-empty lists of non-empty strings. An optional `model` sets that agent's default for immediate and context harness runs; the agent must advertise the same model ID through ACP session config options.

The `queue` configuration key and `AcpQueue*` commands remain for compatibility, but they now configure and operate the single-run context harness; they do not enable sequential dispatch.

Supported agents are OpenCode (`opencode acp`) and Codex through a configurable adapter (default: `pnpm dlx @agentclientprotocol/codex-acp`). Claude Code is not supported.

## Anchored code actions

`:'<,'>AcpAct` is the unified range workflow. It opens a multiline instruction editor in `context` mode by default. Set `default_action = "run"` to execute selections by default instead. In Normal mode, press `m` to toggle between:

- `run`: execute the instruction now, using the selected range as the primary target and previously collected ranges as supporting context.
- `context`: retain the selected range and its optional instruction for a later shared run without starting an agent. The instruction editor may be left empty when the range is supporting context only.

The current mode, agent, and model are displayed in the window title. `<C-s>`, `:w`, and `:wq` submit the selected mode; `<C-a>` changes agent and `<C-m>` selects a model in Normal mode; `<Esc>` or `q` cancels without running or retaining the selection.

Model selection is session-aware and provider-independent. A configured `agents.<name>.model` appears as the initial model. Pressing `<C-m>` starts or reuses a session for the selected agent, then displays the models that agent advertises through ACP session config options. The chosen model is stored on that one task and reapplied immediately before its prompt, including after persistence or retry. Changing the agent loads that agent's configured default, or the provider default when none is configured. If the agent does not advertise a selectable model, the picker reports that limitation.

`:'<,'>AcpContext` and `:'<,'>AcpQueue` remain context-only compatibility commands, but new configurations normally need only an `act` mapping.

Positions are zero-based and end-exclusive internally. Loaded buffers use moving extmarks with unobtrusive virtual text. Persisted anchors retain selected text, a hash, and nearby context. Restoration tries the original position, nearby exact matches, then the full file with context-based duplicate disambiguation. An unresolved anchor becomes `stale` and is never dispatched automatically.

Operator-pending functions are available without default mappings:

```lua
vim.keymap.set("n", "<leader>aa", function()
  return require("acp_nvim").operator_act()
end, { expr = true, desc = "Act on code motion" })
```

## Harness context workflow

Use the harness when one instruction needs multiple ranges. The context set is kept in memory, optionally persisted, and remains separate from execution history:

1. Navigate relevant files, select each range, invoke `:AcpAct`, toggle to `context` with `m`, and submit. The compatibility `:AcpContext` command remains available.
2. Inspect the complete set with `:AcpContextOpen`.
3. Run `:AcpRun`, enter one shared instruction, choose the agent with `<C-a>`, and optionally choose its model with `<C-m>`.
4. The plugin builds one prompt containing every current range and sends one ACP prompt in one session.
5. Review the resulting task normally. The context set remains available for another iteration until explicitly cleared.

Each context may store its own instruction, displayed in `AcpContextOpen` and included beside that range in the generated prompt. `AcpRun` also asks for one shared instruction that coordinates the complete context set; it still creates one task rather than a sequential batch. A second pending harness run is refused. A stale or empty context blocks the combined run until it is removed or re-anchored. Unsaved buffer contents are read when the final prompt is constructed.

The default `prompt.scope = "selection"` treats selected ranges as strict edit boundaries. For an immediate action, the primary selection is editable and supporting contexts are read-only unless they carry their own instruction. For a shared run, every selected range is an edit boundary. The prompt tells the agent to stop and explain when the task cannot be completed without editing outside those ranges. Set `scope = "related"` to permit directly related helpers and files.

`prompt.extra_instructions` appends client-wide guidance. For complete control, `prompt.transform` receives the generated prompt, task, and prompt metadata and must return a non-empty string:

```lua
prompt = {
  scope = "selection",
  extra_instructions = "Preserve public APIs.",
  transform = function(prompt, task, metadata)
    return prompt .. "\n\nUse the project style guide."
  end,
}
```

`:AcpContextOpen` renders each selection as a line-preserving code box with source line numbers. Selections longer than 20 lines show their first and last ten lines with an omitted-line count instead of being flattened into a single preview.

Context and review buffers use semantic highlight groups linked to the active colorscheme: `AcpTitle`, `AcpHelp`, `AcpMetadata`, `AcpSection`, `AcpReady`, `AcpPending`, `AcpError`, `AcpInstruction`, `AcpLineNumber`, `AcpAdded`, `AcpChanged`, and `AcpDeleted`. Override any group after colorscheme setup with `vim.api.nvim_set_hl()`.

Source-buffer annotations follow their owner rather than accumulating per run. A stored range shows one `ACP context` marker while it is pending. Accepting a task consumes the contexts used by that task and clears their markers; contexts added during the run are preserved. Successful runs also consume their contexts immediately when review is disabled. Marking a review as needing changes or reverting it keeps its contexts available. A standalone action advances from `ACP selection` to `ACP running` and `ACP needs review`, then disappears after the review is settled. Acting on a range already stored as context reuses its existing marker.

`:AcpContextOpen` (`:AcpQueueOpen` compatibility alias) displays every selected range and the single active run:

The header reports the latest unresolved run status instead of reverting failed runs to `idle`. A failed run includes its error below the context list. All execution failures—including errors before an ACP session starts—also produce an error notification and an `[error] Task failed: ...` transcript entry, available with `t` or `:AcpTranscript`.

| Key | Action |
| --- | --- |
| `s` | Enter one instruction and run with all contexts |
| `c` | Cancel the active harness run |
| `d` | Remove selected context |
| `K` / `J` | Reorder context in the generated prompt |
| `<CR>` | Jump to selected context |
| `R` | Re-anchor selected context |
| `C` | Confirm and clear the context set |
| `t` | Open transcript |

Review policy `after_each` blocks another context run until the previous result is accepted. `after_queue` is retained for configuration compatibility and behaves as non-blocking review for the single run. `never` records changes without requiring review.

## Sessions

`:AcpSessions` uses `vim.ui.select()` and filters by current/all projects, provider, and title/session ID. Rows show provider, update time, project, title, ID, availability, and provider/local source. Capability-gated `session/list` results are merged with a provider-independent local index, so cached sessions remain searchable offline or when listing is unsupported.

Loading and resuming are different. `session/load` asks the provider to replay history and merges it with cached events without duplicates. `session/resume` reconnects without replay and appends future events. Each is sent only when advertised; otherwise the plugin explains the limitation and offers cached history where possible.

Set `transcript_cache = false` to disable new caches. For an optional installed picker, configure `session_picker = function(entries, callback, opts) ... end` and invoke `callback(entry)` with the selection. No picker is required. Provider-side session deletion is not attempted.

## Permissions

Permission requests open a buffer showing agent, session, tool, operation, proposed command, working directory, affected files, and rationale. Keys are `a` allow once, `s` allow for this session, `d` deny, `c` deny and cancel the task, and `t` open transcript.

Session decisions are memory-only and cleared when the session ends. Destructive or security-sensitive operations are never approved from remembered decisions. Provider-wide `allow_always` and `reject_always` options are never selected. Persisted permission history is bounded and omits commands, environments, and session approvals. The active harness remains waiting while a permission is unresolved.

## Change review

At task start, Git projects record HEAD, staged/unstaged state, relevant untracked files, hashes, loaded buffers, and a worktree baseline containing pre-existing user changes. Git repositories without an initial commit use the bounded filesystem baseline until `HEAD` exists. Completion compares repository state to that baseline to identify added, modified, deleted, staged/unstaged, overlapping, and buffer-divergent files. Agent-reported summaries, tests, warnings, and files are metadata only; discrepancies from actual changes are shown.

Use `:AcpReview`, `:AcpReviewTask [id]`, or `:AcpReviewQueue`. Review-buffer keys are:

With the recommended local mappings, `<leader>xv` opens the latest review. No mapping is installed unless `mappings.review` is configured. The default `after_each` review policy intentionally leaves a completed run in `needs_review` until it is accepted, marked as needing changes, or safely reverted.

`review.max_history` bounds settled review records, keeping the newest 20 by default. Pending `needs_review` records and the active task are never pruned. Set it to `0` to discard each settled record immediately after its decision.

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

Set `reload_changed_buffers = true` to reload loaded buffers after a range action or harness run changes their files on disk. Reload happens after authoritative change detection and before review. Only unmodified buffers whose changedticks still match the task baseline are reloaded; buffers with unsaved or concurrent edits and deleted files are preserved and remain visible as review conflicts.

## Commands

- `:AcpStart [agent]`, `:AcpStop`, `:AcpStatus`
- `:AcpPrompt`, `:AcpCancel`, `:AcpTranscript`
- `:[range]AcpAct`
- `:[range]AcpContext`, `:AcpContextOpen`, `:AcpContextClear`, `:AcpRun`
- Compatibility aliases: `:[range]AcpQueue`, `:AcpQueueOpen`, `:AcpQueueStart`, `:AcpQueueClear`
- `:AcpQueuePause` and `:AcpQueueResume` now explain the one-prompt workflow; ACP prompts cannot be paused
- `:AcpTaskCancel [id]`, `:AcpTaskRetry [id]`
- `:AcpSessions`, `:AcpSessionNew [agent]`, `:AcpSessionLoad`, `:AcpSessionResume`, `:AcpSessionDeleteLocal`
- `:AcpReview`, `:AcpReviewTask [id]`, `:AcpReviewQueue`

## Persistence and safety

Project contexts, task attempts, change records, retained patches, and review decisions are memory-only by default. Enable them across Neovim restarts with:

```lua
persistence = { project_state = true }
```

Existing project-state files are ignored but not deleted while persistence is disabled, so re-enabling it restores them. With persistence enabled, schema version `1` project state is stored below `stdpath("state")/acp-nvim/`. Session indexes, optional transcript caches, and bounded permission history retain their existing independent persistence behavior.

```text
projects/<project-hash>/tasks.json
projects/<project-hash>/queues.json
session_index.json
transcripts/<session-hash>.json
permissions.json
```

Writes use a temporary file and atomic rename. Corrupt files are moved aside; older-schema project files are backed up before an unsupported migration is refused. Legacy pending per-range tasks are converted to context selections when project persistence is enabled and are never dispatched sequentially. Unsaved buffers are never overwritten automatically.

## Tests

The suite requires neither real agent:

```sh
pnpm test
```

It covers transport/framing, anchors, persistent context sets, multi-file prompt aggregation, unsaved buffers, legacy queue migration, single-run enforcement, session discovery/load/resume, model discovery and per-run selection, transcript restoration, permissions, Git baselines, dirty-worktree preservation, authoritative changes, buffer divergence, safe/unsafe reversal, review policies, deterministic buffers, and fake-agent integration.

## Current limitations

- Text prompts only; no embedded resources, images, or audio.
- One active ACP connection and one harness run per working tree; no parallel or sequential batch dispatcher.
- With project persistence disabled, switching away from a project and replacing the in-memory controller does not retain that project's context or review history.
- Session features depend on advertised capabilities; local entries can become stale and provider-side deletion is unavailable.
- Permission requests require a one-shot provider option; permanent provider choices are deliberately ignored.
- Non-Git tracking is bounded to 200 files, eight directory levels, and 1 MiB per retained file; changes beyond that snapshot may not be detected or reversible.
- Git patches above 2 MiB are unavailable for automatic revert. A changed Git index causes revert refusal.
- Re-anchoring accepts replacement line numbers rather than arbitrary characterwise visual selection.
- No parallel execution, worktrees, automatic commits, task graph UI, global permission rules, or bundled picker.
- Filesystem and terminal client capabilities are deliberately not advertised.
- MCP server configuration is not exposed; sessions send an empty `mcpServers` list.
- The transcript is a read-only event view, not a chat composer.

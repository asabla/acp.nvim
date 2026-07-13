# acp.nvim

`acp.nvim` turns selected code ranges into staged instructions for coding agents.
Collect related ranges across files in one workspace, attach local notes, choose
what belongs in the next message, and follow the resulting agent session without
turning Neovim into a general-purpose chat client.

It communicates with coding agents through the
[Agent Client Protocol](https://agentclientprotocol.com/) (ACP).

> [!NOTE]
> acp.nvim is pre-release software. The documented workflow is implemented and
> tested, but the public API may still change before the first stable release.

## Features

- **Staged code context:** collect line ranges, attach per-range instructions,
  reorder them, and stage only the evidence needed for the next message.
- **Immutable queued work:** each send freezes the selected source and captured
  diagnostics before entering a session's FIFO queue.
- **Reusable or isolated sessions:** reuse one workspace session, create a new
  session per message, or explicitly target a compatible existing session.
- **Concise transcripts:** follow agent messages, plans, current activity,
  failures, permissions, tool counts, and harness-provided diffs.
- **Editor-safe file updates:** refresh clean buffers and make unsaved-buffer
  reconciliation an explicit keep, merge, or reload decision.
- **Capability-driven ACP support:** session discovery, loading, and resumption
  are enabled only when the selected harness advertises them.

## Requirements

- Neovim 0.10 or newer.
- [snacks.nvim](https://github.com/folke/snacks.nvim) with its picker enabled.
- OpenCode or the Codex ACP adapter available on `$PATH`.
- Git is optional. It is used only to attempt a three-way merge when a harness
  changes a file whose buffer has unsaved edits.

## Quick start

Install the plugin with your normal Neovim package manager. This `lazy.nvim`
spec selects OpenCode and opts into a small set of example mappings:

```lua
{
  "asabla/acp.nvim",
  dependencies = {
    {
      "folke/snacks.nvim",
      opts = { picker = { enabled = true } },
    },
  },
  config = function()
    require("acp_nvim").setup({
      harness = "opencode",
      mappings = {
        add_context = "<leader>aa",
        add_context_with_instruction = "<leader>ai",
        remove_context = "<leader>ad",
        open_context = "<leader>ac",
        open_sessions = "<leader>as",
      },
    })
  end,
}
```

Before opening a session, make sure the selected harness executable is on
`$PATH`:

- `harness = "opencode"` uses the native `opencode acp` command from
  [OpenCode](https://opencode.ai/docs/acp/).
- `harness = "codex"` uses the official
  [`codex-acp`](https://github.com/agentclientprotocol/codex-acp) adapter.

Restart Neovim and verify the Neovim version, Snacks dependency, and selected
harness executable:

```vim
:checkhealth acp_nvim
```

### Try it

1. Open a file, visually select one or more lines, and press `<leader>aa` or run
   `:'<,'>AcpContextAdd`.
2. Run `:AcpContext` or press `<leader>ac` to open the workbench.
3. Press `a` to stage all collected context, then `e` to focus the overall
   instruction pane.
4. Write the task and press `<C-s>`. The staged context is frozen and enqueued;
   the target session transcript opens automatically.

No harness process starts during `setup()` or context collection. The first
send or `:AcpSessions` visit connects lazily. Run `:help acp-nvim` for the
in-editor reference.

## Configuration

The `harness` option selects a built-in agent launch definition. The quick start
shows the default `opencode` harness. To use Codex, change the harness:

```lua
require("acp_nvim").setup({
  harness = "codex",
})
```

The optional `model` setting accepts an identifier supported by the selected
harness; OpenCode identifiers use its `provider/model` form. The setting is
applied through the model configuration option advertised by ACP when a session
is created. Sending fails clearly if a model was configured but the harness
does not advertise such an option.

acp.nvim does not call `Snacks.setup()` or modify the user's Snacks
configuration. Its presentation layer is tested with Snacks 2.31.0.

<details>
<summary>Default configuration</summary>

```lua
{
  harness = "opencode",
  model = nil,
  session_policy = "reuse",       -- "reuse" or "new"
  permission_presentation = "auto", -- "auto" or "notify"
  idle_timeout = 300000,
  request_timeout = 30000,
  input = {
    width = 80,
    max_height = 0.8, -- fraction of editor height; values above 1 are rows
  },
  ui = {
    context = {
      width = 0.9,
      height = 0.85,
      list_width = 0.35,
      instruction_height = 0.28,
    },
    transcript = {
      position = "right", -- "float", "left", "right", "top", or "bottom"
      width = 0.45,
      height = 0.8,
    },
    sessions = {
      width = 0.9,
      height = 0.8,
    },
  },
  mappings = {
    add_context = false,
    add_context_with_instruction = false,
    remove_context = false,
    open_context = false,
    open_sessions = false,
  },
}
```

</details>

Mappings are opt-in and work in normal and visual mode. A normal-mode context
captures the cursor line; a visual-mode context captures the selected lines.

Context notes and focused instruction prompts use a multiline Snacks window.
Its width stays fixed while wrapped text and explicit newlines grow the height
up to `input.max_height`. Press `<C-s>` or `:write` to submit; press `<C-c>`
or `q` in normal mode to cancel. The defaults are 80 columns and 80% of the
available editor height. Set `max_height` above `1` to use an exact row limit
instead of a fraction.

## Detailed workflow

The quick start stages and sends one range. The full workbench also supports
multiple ranges, per-range instructions, selective staging, and explicit
session targeting:

1. Run `:AcpContextAdd` over a range, or use the configured mapping.
2. Add another range with `:AcpContextAddInstruction` and enter its local note.
3. Open `:AcpContext`.
4. Stage contexts with `x` or stage all with `a`.
5. Press `e` to enter the overall-instruction pane and write the task.
6. Press `<C-s>` from the instruction pane, or `s` from the context list, to
   enqueue the frozen message under `session_policy`. Use normal-mode `S` from
   either pane to choose an existing session for the context workspace first.
   Sending a blank instruction opens the focused multiline prompt.
7. Follow the transcript that opens for the target session.

Context annotations use extmarks and follow edits while the buffer remains
loaded. Staged contexts are removed only after enqueue succeeds; unstaged
contexts remain.

### Commands

| Command | Purpose |
| --- | --- |
| `:[range]AcpContextAdd` | Add lines as context |
| `:[range]AcpContextAddInstruction` | Add lines and prompt for a local note |
| `:[range]AcpContextRemove` | Remove contexts intersecting these lines |
| `:AcpContext` | Open the context staging view |
| `:AcpSessions` | Connect lazily and open the session picker |

### Context workbench

The Snacks workbench has a context list, a source preview, and an editable
overall-instruction pane. `[ ]` means the context is unstaged and will not be
sent; `[x]` means it is staged for the next message. Moving through the list
updates the source preview without putting generated text in the editable
instruction buffer. The preview uses the source filetype for syntax
highlighting.

| Key | Action |
| --- | --- |
| `e` | Edit the overall instruction |
| `x` | Toggle the context under the cursor |
| `a` / `u` | Stage all / unstage all |
| `d` | Remove context |
| `J` / `K` | Move context down / up |
| `<CR>` | Open its source |
| `s` | Send staged context |
| `S` | Choose a workspace session and send staged context |

In the instruction pane, `<C-s>` or `:write` sends under the configured policy;
normal-mode `S` opens the session picker, and normal-mode `q` closes the
workbench while retaining the draft. Ctrl+Shift+S is intentionally not a
default because many terminals cannot distinguish it reliably from Ctrl+S.

### Highlights

Collected source text is never recolored. Its signs/virtual labels and the
generated views use highlight groups linked to standard colorscheme groups:
`AcpNvimTitle`, `AcpNvimHelp`, `AcpNvimMarker`,
`AcpNvimSource`, `AcpNvimStaged`, `AcpNvimUnstaged`, `AcpNvimCode`,
`AcpNvimUser`, `AcpNvimAgent`, `AcpNvimStatus`, `AcpNvimActive`, and
`AcpNvimError`. Override these with `nvim_set_hl()` after setup if desired.

### Session transcripts

The transcript emphasizes user and agent messages, the current operation,
plans, failed tools, permission attention, and the total tool-call count when no
tool is active. Raw tool inputs, outputs, and reasoning are not rendered.
Harness-provided structured file changes appear as unified diffs under
`Changes`.

Press `c` to cancel the active prompt, `q` to cancel the next queued message,
and `p` to answer a pending permission when
`permission_presentation = "notify"`. The plugin presents exactly the choices
supplied by the harness.

### Permissions

With `permission_presentation = "auto"`, a focused `vim.ui.select()` prompt
opens as soon as the harness requests permission. With `"notify"`, Neovim shows
a notification and the request remains available through `p` in that session's
transcript. Decisions use only the choices supplied by the harness and are not
persisted by acp.nvim.

The Snacks session picker uses ACP `session/list` only when the harness
advertises it and loads selected history only when `loadSession` is supported.
Unsupported history is simply absent. The picker requests the harness-wide
session list, so sessions from other working directories remain discoverable.
Their reported working directories are shown and are used when loading them.
Selecting an attached session opens its transcript; selecting a historical
session loads its history first.

Choosing a session from the context workbench is workspace-safe: only sessions
whose canonical `cwd` matches the frozen context are offered. A running session
accepts the message into its FIFO queue. Detached and historical sessions are
resumed or loaded before enqueueing. Cancelling selection or failing to attach
preserves the staged context and instruction. Under `session_policy = "reuse"`,
the selected session becomes that workspace's reused session for later sends.

## Sessions and connections

With `session_policy = "reuse"`, messages for the project reuse one session and
run FIFO. With `"new"`, each message creates an independent session. Connections
start on the first send or session-picker visit, stop when Neovim exits, and stop
after `idle_timeout` when all local sessions are idle.

The harness connection is Neovim-instance scoped, while reusable session
bindings are keyed independently by canonical workspace. Workspace identity is
resolved when context is frozen, not when `setup()` runs. A message whose
contexts span multiple repositories is rejected instead of being sent under an
ambiguous working directory.

The subprocess has one launch directory because that is how operating systems
start processes, but it is not used as session identity. Every ACP
`session/new`, `session/load`, and `session/resume` request gets the canonical
workspace for that operation. `session/list` is deliberately unfiltered; ACP's
optional `cwd` parameter would otherwise hide sessions from other projects.
OpenCode and Codex ACP adapters are therefore handled by the same
protocol-level workspace model.

State collected by the plugin is memory-only. Harness-provided session history
can be rediscovered after reconnecting; local context and queues cannot.

Idle disconnect preserves local session identity and marks sessions detached.
Before another queued message is sent, the plugin uses negotiated
`session/resume`; if unavailable it uses `session/load` and deduplicates replayed
messages and tools by ACP identity. If neither capability exists, continuity is
refused with an actionable error rather than silently creating a replacement
session.

## Buffer safety

The harness edits files on disk. When a structured ACP diff matches disk state,
clean loaded buffers refresh automatically. Dirty buffers prompt to keep their
contents, attempt a Git three-way merge, or explicitly reload from disk. A
failed or conflicting merge preserves the buffer.

## Security

Prompts can contain source, diagnostics, paths, and local instructions. They are
sent to the selected harness. The harness subprocess inherits Neovim's
environment; each session receives its canonical workspace through ACP.
Permission requests are never globally auto-approved. Raw ACP logging is not
enabled by this release.

## Tests

```sh
pnpm test
```

The suite runs in clean headless Neovim, launches a bundled fake ACP process,
and requires no real harness or network access.

## Current limitations

- Context capture is linewise; exact visual columns are not retained.
- Tree-sitter symbols are not yet included. Diagnostics are currently collected
  only from the first line of each staged context.
- Claude Code, custom harness paths, persistence, parallel worktrees, chat UI,
  accept/needs-changes state, rollback, and inferred Git diffs are out of scope.
- File diffs and automatic buffer reconciliation require structured diff content
  from the harness.
- Harnesses may report sessions whose recorded working directories no longer
  exist. They remain visible in the picker, but the harness may refuse to load
  their transcripts until the directory is restored.
- Usage and model metadata are not yet shown in session buffers.
- Only one harness is configured per Neovim setup.

See [product behavior and scope](docs/product.md),
[architecture](docs/architecture.md), and
[research references](docs/references.md).

## License

acp.nvim is released under the [MIT License](LICENSE).

# acp.nvim

`acp.nvim` is a Neovim-native client for coding harnesses that implement the
[Agent Client Protocol](https://agentclientprotocol.com/). Collect code ranges,
stage the ranges relevant to your next instruction, send an immutable message,
and follow the harness session in a concise transcript.

The first release supports OpenCode and Codex. It requires Neovim 0.10 or newer.
Git is optional and is used only to attempt a three-way merge when a harness
changes a file whose buffer has unsaved edits.

## Installation

Install the plugin with your normal Neovim package manager. For `lazy.nvim`:

```lua
{
  "asabla/acp.nvim",
  config = function()
    require("acp_nvim").setup()
  end,
}
```

The selected harness executable must be on `$PATH`:

- OpenCode uses its native `opencode acp` command.
- Codex uses the official `codex-acp` adapter executable.

Run `:checkhealth acp_nvim` to verify Neovim and the selected executable.
Harness processes are not started by `setup()`.

The native views have no dependencies. To use the optional Telescope backend,
also install
[nvim-telescope/telescope.nvim](https://github.com/nvim-telescope/telescope.nvim)
and its required dependencies with your package manager. acp.nvim does not call
`telescope.setup()` or pin a Telescope version; select a Telescope release
compatible with your Neovim.

## Configuration

OpenCode example:

```lua
require("acp_nvim").setup({
  harness = "opencode",
  model = "openai/gpt-5.5",
  session_policy = "reuse",
  permission_presentation = "auto",
  mappings = {
    add_context = "<leader>aa",
    add_context_with_instruction = "<leader>ai",
    remove_context = "<leader>ad",
    open_context = "<leader>ac",
    open_sessions = "<leader>as",
  },
})
```

Codex example:

```lua
require("acp_nvim").setup({
  harness = "codex",
  model = "gpt-5.5",
  session_policy = "reuse",
  permission_presentation = "auto",
  mappings = {
    add_context = "<leader>aa",
    add_context_with_instruction = "<leader>ai",
    remove_context = "<leader>ad",
    open_context = "<leader>ac",
    open_sessions = "<leader>as",
  },
})
```

`model` is a first-class option. It is applied through the model configuration
option advertised by ACP when a session is created. Sending fails clearly if a
model was configured but the harness does not advertise such an option.

Defaults:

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
    backend = "native", -- "native" or "telescope"
    telescope = {},      -- options forwarded to both ACP pickers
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

Mappings are opt-in and work in normal and visual mode. A normal-mode context
captures the cursor line; a visual-mode context captures the selected lines.

Context notes and the focused overall-instruction prompt use a multiline
floating buffer. Its width stays fixed while wrapped text and explicit newlines
grow the height up to `input.max_height`. Press `<C-s>` or `:write` to submit;
press `<C-c>` or `q` in normal mode to cancel. The defaults are 80 columns and
80% of the available editor height. Set `max_height` above `1` to use an exact
row limit instead of a fraction.

### Telescope views

Enable the optional picker mode with:

```lua
require("acp_nvim").setup({
  ui = {
    backend = "telescope",
    telescope = {
      layout_strategy = "horizontal",
      layout_config = { width = 0.9, height = 0.8 },
    },
  },
})
```

`ui.telescope` is passed to both custom pickers, so normal Telescope layout,
sorting, and appearance options apply. Telescope is required only when one of
these views is opened. `:checkhealth acp_nvim` reports a configured but missing
installation.

For a vertical layout, use strategy-valid options without a horizontal-only
`preview_width`:

```lua
ui = {
  backend = "telescope",
  telescope = {
    layout_strategy = "vertical",
    layout_config = {
      width = 0.9,
      height = 0.9,
      prompt_position = "top",
    },
  },
}
```

The context picker previews the overall instruction, local note, location, and
selected source. Its actions are:

| Mode | Key | Action |
| --- | --- | --- |
| Insert/normal | `<Tab>` | Stage or unstage context |
| Insert | `<C-e>` / `<C-s>` | Edit overall instruction / send staged context |
| Normal | `x`, `a`, `u` | Toggle, stage all, unstage all |
| Normal | `d`, `J`, `K` | Remove, move down, move up |
| Normal | `e`, `s`, `<CR>` | Edit instruction, send, open source |

The session picker previews attached transcripts and refreshes statuses while
open. `<CR>` opens an attached session or loads a discovered historical one.
Session transcript buffers remain native so cancellation and permission actions
keep their normal buffer-local behavior.

## Workflow

1. Run `:AcpContextAdd` over a range, or use the configured mapping.
2. Add another range with `:AcpContextAddInstruction` and enter its local note.
3. Open `:AcpContext`.
4. Stage contexts with `x` or stage all with `a`.
5. Press `e` and write the overall instruction above the preview marker, or
   press `s` with it blank to enter it in the multiline prompt.
6. Press `s` or `:write` to enqueue the frozen message.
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
| `:AcpSessions` | Connect lazily and open the session dashboard |

### Context buffer

The preview contains every collected context. `[ ]` means the context is
unstaged and will not be sent; `[x]` means it is staged for the next message.
The `context preview` marker separates the editable overall instruction above
from the generated preview below. The buffer also displays this key legend.

| Key | Action |
| --- | --- |
| `e` | Edit the overall instruction |
| `x` | Toggle the context under the cursor |
| `a` / `u` | Stage all / unstage all |
| `d` | Remove context |
| `J` / `K` | Move context down / up |
| `<CR>` | Open its source |
| `s` or `:write` | Send staged context |

### Highlights

Collected source text is never recolored. Its signs/virtual labels and the
generated views use highlight groups linked to standard colorscheme groups:
`AcpNvimTitle`, `AcpNvimHelp`, `AcpNvimMarker`,
`AcpNvimSource`, `AcpNvimStaged`, `AcpNvimUnstaged`, `AcpNvimCode`,
`AcpNvimUser`, `AcpNvimAgent`, `AcpNvimStatus`, `AcpNvimActive`, and
`AcpNvimError`. Override these with `nvim_set_hl()` after setup if desired.

### Session buffers

The transcript emphasizes user and agent messages, the current operation,
plans, failed tools, permission attention, and the completed tool-call count.
Raw tool inputs, outputs, and reasoning are not rendered. Harness-provided
structured file changes appear as unified diffs under `Changes`.

Press `c` to cancel the active prompt, `q` to cancel the next queued message,
and `p` to answer a pending permission when
`permission_presentation = "notify"`. The plugin presents exactly the choices
supplied by the harness.

The dashboard uses ACP `session/list` only when the harness advertises it and
loads selected history only when `loadSession` is supported. Unsupported
history is simply absent. Discovery is scoped to the canonical workspace shown
in the dashboard header; a loading state is rendered until discovery finishes.

## Sessions and connections

With `session_policy = "reuse"`, messages for the project reuse one session and
run FIFO. With `"new"`, each message creates an independent session. Connections
start on the first send or dashboard visit, stop when Neovim exits, and stop
after `idle_timeout` when all local sessions are idle.

The harness connection is Neovim-instance scoped, while reusable session
bindings are keyed independently by canonical workspace. Workspace identity is
resolved when context is frozen, not when `setup()` runs. A message whose
contexts span multiple repositories is rejected instead of being sent under an
ambiguous working directory.

The subprocess has one launch directory because that is how operating systems
start processes, but it is not used as session identity. Every ACP
`session/new`, `session/list`, `session/load`, and `session/resume` request gets
the canonical workspace for that operation. OpenCode and Codex ACP adapters are
therefore handled by the same protocol-level workspace model.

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
- Tree-sitter symbols are not yet included; intersecting diagnostics are.
- Claude Code, custom harness paths, persistence, parallel worktrees, chat UI,
  accept/needs-changes state, rollback, and inferred Git diffs are out of scope.
- File diffs and automatic buffer reconciliation require structured diff content
  from the harness.
- Usage and model metadata are not yet shown in session buffers.
- Only one harness is configured per Neovim setup.

See [product decisions](docs/product.md), [architecture](docs/architecture.md),
and [research references](docs/references.md).

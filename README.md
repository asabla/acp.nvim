# acp.nvim

[![CI](https://github.com/asabla/acp.nvim/actions/workflows/ci.yml/badge.svg)](https://github.com/asabla/acp.nvim/actions/workflows/ci.yml)

`acp.nvim` turns selected code ranges into staged instructions for coding agents.
Collect related ranges across files in one workspace, attach local notes, choose
what belongs in the next message, and follow the resulting agent session without
turning Neovim into a general-purpose chat client.

It communicates with coding agents through the
[Agent Client Protocol](https://agentclientprotocol.com/) (ACP).

> [!NOTE]
> acp.nvim is pre-release software. The documented workflow is implemented and
> tested, but the public API may still change before the first stable release.

![Animated acp.nvim workflow showing code selection, staged context, an instruction, agent progress, and a structured diff](docs/assets/demo.gif)

*Select a range, stage it with an instruction, and follow the ACP session. This
recording uses the repository's deterministic local demo harness and does not
contact a model provider. [View the static frame](docs/assets/demo.png).*

## Features

- **Staged code context:** collect line ranges, attach per-range instructions,
  reorder them, and stage only the evidence needed for the next message.
- **Immutable queued work:** each send freezes the selected source and
  diagnostics overlapping any staged line before entering a session's FIFO
  queue.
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
- OpenCode or the Codex ACP adapter on `$PATH` or supplied via `command`.
- Git is optional. It is used only to attempt a three-way merge when a harness
  changes a file whose buffer has unsaved edits.

## Agent setup

acp.nvim starts the configured agent as a subprocess. Install and authenticate
that agent before opening a session; acp.nvim does not install agents, manage
provider accounts, or store credentials. The subprocess inherits Neovim's
environment, so environment-based credentials must be available to the process
that launches `nvim`.

### OpenCode (default)

Install OpenCode using one of its documented methods:

```sh
# Installer
curl -fsSL https://opencode.ai/install | bash

# Homebrew (macOS or Linux)
brew install anomalyco/tap/opencode

# npm
npm install -g opencode-ai
```

See the [OpenCode installation guide](https://opencode.ai/docs/#install) for
Windows, Arch Linux, alternative package managers, Docker, and release
binaries. Confirm that the installed command is discoverable:

```sh
opencode --version
```

Then run `opencode`, enter `/connect`, select an LLM provider, and complete the
provider's prompts. Use `/models` to select a model. The
[OpenCode provider guide](https://opencode.ai/docs/providers/) covers
provider-specific credentials and configuration. OpenCode stores credentials
added through `/connect` in its user data directory. Verify configured
credentials after leaving the TUI:

```sh
opencode auth list
```

Some providers, including Amazon Bedrock, use environment credentials instead
and therefore do not appear in `opencode auth list`. Export those provider
variables before launching Neovim. acp.nvim starts `opencode acp` automatically;
do not add `acp` to the `harness` setting.

### Codex

The `codex` harness launches the official
[`@agentclientprotocol/codex-acp`](https://github.com/agentclientprotocol/codex-acp)
adapter directly, so install its executable globally rather than relying on a
one-shot `npx` command:

```sh
npm install -g @agentclientprotocol/codex-acp
codex-acp --version
```

The adapter includes a compatible Codex dependency. Choose one authentication
path before starting Neovim:

**ChatGPT account:** run the adapter's login command once and finish the browser
flow. The resulting Codex login is reused by later `codex-acp` processes.

```sh
codex-acp login
```

**OpenAI API key:** make the key and the adapter's API-key auth selection
available to Neovim's environment. `CODEX_API_KEY` takes precedence;
`OPENAI_API_KEY` is also supported as a fallback.

```sh
export CODEX_API_KEY="<api-key>"
export DEFAULT_AUTH_REQUEST='{"methodId":"api-key"}'
nvim
```

Use your shell's secure credential integration rather than committing a key to
your Neovim configuration. GUI launchers may not inherit shell variables; in
that case, configure the launcher's environment or start Neovim from the shell
where the variables are set.

acp.nvim does not yet send ACP `authenticate` requests. The pre-authenticated
ChatGPT flow and `DEFAULT_AUTH_REQUEST` API-key flow above avoid that missing
client step. Interactive authentication offered by the adapter and custom
gateway authentication are not currently available through acp.nvim.

### Troubleshooting agent setup

After configuring acp.nvim, restart Neovim and run `:checkhealth acp_nvim`. The
health check verifies the configured executable, Neovim version, and Snacks; it
does not contact the provider or validate credentials.

| Symptom | Check |
| --- | --- |
| The health check reports a missing executable | Run `:echo exepath('opencode')` or `:echo exepath('codex-acp')`. Reinstall the agent or fix the environment used to launch Neovim. |
| OpenCode reports no provider or model | Run `opencode`, use `/connect`, select a model with `/models`, then verify stored credentials with `opencode auth list`. For environment-based providers, confirm their variables exist before starting Neovim. |
| Codex says authentication is required | Run `codex-acp login`, or provide an API key and `DEFAULT_AUTH_REQUEST` exactly as shown above, then restart Neovim. |
| The agent works in a terminal but not in GUI Neovim | The GUI did not inherit the same `PATH` or credential variables. Configure its launch environment or start `nvim` from the working shell. |
| Authentication changed while Neovim was open | Restart Neovim so the next agent subprocess sees the new login or environment. |

For context, session, permission, and buffer-update failures, see the full
[troubleshooting guide](docs/troubleshooting.md).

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

Complete the agent setup above for the selected `harness`, restart Neovim, and
verify the Neovim version, Snacks dependency, and agent executable:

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

To use an absolute path or a wrapper, set `command` to the complete argument
list for the selected harness. For example, to launch OpenCode through a
local wrapper that forwards its arguments, use

```lua
require("acp_nvim").setup({
  harness = "opencode",
  command = { "/opt/my tools/acp-wrapper", "opencode", "acp" },
})
```

For a direct launch, use `command = { "/opt/bin/opencode", "acp" }` or
`command = { "/opt/bin/codex-acp" }` with the matching harness. The list
replaces the full default command. Neovim passes each string literally without
shell expansion. Keep credentials out of arguments. Wrappers must reserve
stdout for ACP and send diagnostics to stderr. `:checkhealth acp_nvim` checks
the first executable in the list.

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
  command = nil,                  -- use the harness default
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
loaded. Deleting the range, unloading the buffer, or renaming the file can
mark a context as stale. Sending stops if any staged context is stale. Press
`x` to unstage it, or `d` to remove it and then add the range again. Your
draft and staged contexts remain until enqueue succeeds.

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

The header shows the current model ID and context usage (used tokens / window
size) when reported by the harness. A separate `Tokens` line shows input,
output, and total counts from the latest prompt response if supplied. These
optional counts come directly from the harness. acp.nvim does not estimate
usage or add counts across turns.

Press `c` to cancel the active prompt, `q` to cancel the next queued message,
and `p` to answer a pending permission when
`permission_presentation = "notify"`. The plugin presents exactly the choices
supplied by the harness.

### Permissions

With `permission_presentation = "auto"`, permission requests open one at a
time in arrival order. With `"notify"`, press `p` in the session transcript
for each pending request. The transcript shows how many are waiting.
Dismissing a selector cancels that request. Cancelling the turn with `c`
cancels all outstanding requests for that session. Decisions use only the
choices supplied by the harness and are never saved.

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
run FIFO. Sends made while the session starts share its creation and model setup.
If setup fails, all waiting sends report the error and you can retry.
With `"new"`, each message creates an independent session. Connections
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

The harness edits files on disk. When a live ACP diff matches disk state,
clean, modifiable file buffers refresh automatically. Dirty buffers prompt to
keep their contents, attempt a Git three-way merge, or reload from disk.
If the buffer or file changes while you decide or Git runs, acp.nvim skips
the update. Failed merges and conflicts also preserve your edits. Replaying
session history only displays the diffs.

## Security

Prompts can contain source, diagnostics, paths, and local instructions. They are
sent to the selected harness. The harness subprocess inherits Neovim's
environment; each session receives its canonical workspace through ACP.
Permission requests are never globally auto-approved. Raw ACP logging is not
enabled by this release.

## Tests

```sh
nvim --clean --headless -l tests/run.lua
```

The suite runs in clean headless Neovim, launches a bundled fake ACP process,
and requires no real harness or network access. `pnpm test` runs the same
command as an optional convenience wrapper. CI runs the suite and validates the
Vim help on Neovim 0.10.4 and the current stable release.

## Getting help

Run `:checkhealth acp_nvim` and review the
[troubleshooting guide](docs/troubleshooting.md). When reporting a problem,
include the versions, health output, minimal configuration, and reproduction
steps described there, after removing source code and credentials.

## Current limitations

- Context capture is linewise; exact visual columns are not retained.
- Tree-sitter symbols are not yet included.
- Claude Code, persistence, parallel worktrees, chat UI,
  accept/needs-changes state, rollback, and inferred Git diffs are out of scope.
- File diffs and automatic buffer reconciliation require structured diff content
  from the harness.
- Harnesses may report sessions whose recorded working directories no longer
  exist. They remain visible in the picker, but the harness may refuse to load
  their transcripts until the directory is restored.
- ACP interactive authentication is not implemented; use the documented
  pre-authentication or inherited API-key flow for the selected harness.
- Only one harness is configured per Neovim setup.

See [product behavior and scope](docs/product.md),
[architecture](docs/architecture.md), and
[research references](docs/references.md).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for development, testing, documentation,
and pull request expectations. Maintainers can follow the documented tag and
automated GitHub Release process in [RELEASING.md](RELEASING.md).

## License

acp.nvim is released under the [MIT License](LICENSE).

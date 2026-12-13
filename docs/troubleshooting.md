# Troubleshooting

Start with the checks below before changing configuration:

```vim
:checkhealth acp_nvim
:messages
:version
```

The health check verifies the Neovim version, selected harness executable, and
Snacks presentation dependency. It does not start the harness, contact a model
provider, or validate credentials. ACP processes start only when a message is
sent or the session picker needs a connection.

## Installation and startup

| Symptom | What to check |
| --- | --- |
| `Missing ... executable` | Run `:echo exepath('opencode')` or `:echo exepath('codex-acp')`. Check the `PATH` inherited by the process that launched Neovim. |
| The agent works in a shell but not GUI Neovim | GUI applications often inherit a different `PATH` and credential environment. Configure the launcher or start `nvim` from the working shell. |
| Authentication fails | Complete the selected harness's setup in [Agent setup](../README.md#agent-setup), then restart Neovim so new subprocesses inherit the updated login or environment. |
| Snacks is unavailable | Install `folke/snacks.nvim` and enable its picker. acp.nvim does not call `Snacks.setup()` for you. |
| Setup succeeds but no agent process appears | This is expected. `setup()` and context collection do not connect; the first send or `:AcpSessions` visit starts the harness lazily. |

If you set `command`, check that its first entry is executable from Neovim.
Include all arguments the wrapper or agent needs, including `acp` for OpenCode.
Use absolute paths when GUI Neovim inherits a different `PATH`.

If a configured `model` cannot be applied, confirm that the selected harness
advertises a model configuration option and that the identifier is valid for
that harness. acp.nvim deliberately fails instead of silently using another
model.

## Context and sending

### `context requires a file-backed buffer`

Context can only be captured from a buffer with a file path. Save a new buffer
to a file, then add the range again. Unnamed buffers are not valid source
context. Generated previews and other special buffers cannot supply context.

### `stale context`

The original range is no longer available. This can happen when the marked
lines are deleted, the source buffer is unloaded, or its name changes.
In `:AcpContext`, unstage the entry with `x` to send the remaining ranges.
To replace it, remove it with `d` and add the intended lines again. Reopening
the file alone cannot restore the selection.

### `no contexts are staged`

Collected ranges are not automatically included in every message. Open
`:AcpContext`, press `x` on individual entries or `a` to stage all entries, then
send again.

### `contexts span multiple workspaces`

One message must belong to one canonical workspace. Unstage ranges from the
other repository and send separate messages. This protects the ACP session's
working-directory boundary.

If choosing a session fails or shows no candidates, remember that a context
send only offers sessions whose canonical working directory matches the frozen
context. Cancelling the picker preserves the staged ranges and instruction.

## Sessions and history

Session discovery, loading, and resumption depend on capabilities advertised by
the harness. A missing historical session can mean that `session/list` or
`session/load` is unsupported; acp.nvim does not emulate those operations with
provider-specific behavior.

History is harness-owned. Local context, draft state, session queues, and
workspace-to-session bindings are memory-only and do not survive Neovim exit.
If an idle connection closes, acp.nvim reconnects a known session with
`session/resume`, or with `session/load` when available. If the harness supports
neither operation, continuity is refused rather than replaced with a new
session.

A harness may list a session whose recorded working directory no longer
exists. Restore that directory or start a new session in an existing workspace;
the harness may reject loading the old transcript.

## Permissions

With `permission_presentation = "auto"`, a `vim.ui.select()` prompt opens when
the harness requests permission. With `"notify"`, open that session's
transcript and press `p`. Choices come from the harness and decisions are not
persisted by acp.nvim.

If no permission prompt is visible, check `:messages` for the session ID and
open `:AcpSessions`. Pressing `p` in a session without a pending request reports
that there is nothing to answer.

## Files changed on disk

acp.nvim reconciles a loaded buffer only when the harness sends a structured
ACP diff that matches the resulting disk content:

- A clean, modifiable file buffer reloads automatically for live updates.
- Diffs replayed from session history appear only in the transcript.
- An unsaved buffer offers **Merge changes**, **Keep buffer**, and
  **Reload from disk**.
- **Merge changes** requires Git and attempts a three-way merge.
- A failed or conflicting merge preserves the current buffer.
- If an update is skipped because the buffer or file changed while the
  selector was open or Git was running, compare your latest edits with the
  file on disk before deciding whether to reload.

If no update appears, compare the file on disk with the buffer and inspect the
session transcript for a `Changes` section. acp.nvim does not infer file changes
from Git when the harness omits structured diff content.

## Reporting a problem

Please include:

- the exact steps and error from `:messages`;
- `nvim --version` and the selected harness's `--version` output;
- the relevant part of your `require("acp_nvim").setup()` call;
- the result of `:checkhealth acp_nvim`;
- whether Neovim was launched from a terminal or GUI; and
- whether the source buffer had unsaved changes.

Reduce the case where possible. Redact source code, prompts, paths, API keys,
tokens, and environment values before sharing output. Raw ACP protocol logging
is not available in the current release.

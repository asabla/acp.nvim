# Product definition and first-release scope

## Product definition

`acp.nvim` is a Neovim-native ACP client for collecting code context, sending
frozen contextual messages to reusable or isolated harness sessions, and
inspecting those sessions through a concise transcript.

It is not a task manager, a Git abstraction, a review-decision system, or a
general-purpose chat interface.

## Primary workflow

The first release is useful when a developer can reliably:

1. Mark one interval of code as context.
2. Mark another interval with its own local instruction.
3. Open a context view and inspect the complete working set.
4. Stage the contexts needed for the next message.
5. Write one overall instruction.
6. Send under the configured policy or choose an existing workspace session.
7. Follow a human-facing transcript through completion.

## Context working set

A context is evidence for a future message, not an edit boundary. It contains:

- a file path and exact position or range;
- captured source text;
- an optional local instruction;
- optional Tree-sitter structural information;
- optional LSP symbols and diagnostics.

Tree-sitter and LSP data enrich context when available. A cursor-only context is
still useful with only its file and position. Contexts remain visible in source
buffers through Neovim signs, extmarks, or virtual text.

The context view combines the useful parts of `git status` and
`git commit --verbose`:

- contexts are staged or unstaged individually;
- stage-all and unstage-all operations are available;
- contexts can be removed, reordered, inspected, and opened at their source;
- an editable overall instruction sits above a verbose preview of staged code,
  local instructions, diagnostics, and structural metadata.

Sending succeeds atomically from the user's perspective: the overall
instruction and staged contexts are frozen into an immutable queued message,
then those staged contexts are removed from the working set. Unstaged contexts
remain. If enqueueing fails, no contexts are removed.

## Sessions, messages, and queues

The harness is authoritative for session identity and history. The plugin does
not maintain a parallel task or review history.

A queued message contains the overall instruction, frozen contexts and local
notes, available structural and diagnostic metadata, project root, harness,
model, and session policy. Messages waiting in one session run first-in,
first-out. Pending messages are immutable and cancellable; they are not editable
or reorderable.

The default policy reuses the current project session and queues later messages
while one prompt is active. Cancelling the active prompt preserves the session
and allows its next message to start. The alternative policy creates a fresh
session per message, allowing independent sessions to run concurrently.

An explicit send may target any listed session whose canonical workspace
matches the frozen context. Historical or detached targets are loaded or
resumed before enqueueing, and running targets receive the message FIFO. Under
the reuse policy, explicit selection replaces the workspace's reuse binding.
Cancelling selection leaves the context working set unchanged.

Connections belong to one Neovim instance. They start lazily when the user
first opens the session picker, explores sessions, attaches, or sends work.
Context collection alone does not connect. A connection closes when Neovim
exits or after every session is idle and no activity occurs for five minutes.

This ownership boundary must be documented and isolated in the implementation.
A future external daemon may provide cross-instance or exit-surviving sessions,
but it is not part of the first release.

## Session picker and detail

The top-level picker is intentionally small. It lists the selected harness's
available sessions across working directories, their reported directory, and
whether each session is running or idle. Its primary actions are opening an
attached session and loading available history. New sessions are created by
sending work under the configured session policy.

Session detail presents the interaction stream:

- user messages and coherent agent responses are prominent;
- the currently active operation is shown while a session is running;
- a completed turn shows its total tool-call count;
- plans are compact and update in place;
- read and search tools remain collapsed by default;
- failures and permission requests are prominent;
- model, usage, and session state belong in metadata rather than message text;
- tool details and raw input/output are available only on demand;
- raw ACP traffic appears only in explicit debug logs.

Changed files and diffs are rendered only when the harness supplies structured
session data for them. The plugin does not infer that the repository's current
Git diff belongs to a particular current or historical session.

## Permissions

Permission requests are handled directly in Neovim. By default a focused
permission window opens automatically. A notification-only presentation is
configurable, but unresolved requests always remain visibly associated with
their session.

The client presents exactly the choices supplied by the harness. It does not
invent approval scopes, persist decisions, or implement separate permission
rules in the first release.

## Buffer reconciliation

Harnesses work against files, so disk content is authoritative.

- Unmodified loaded buffers refresh automatically after relevant disk changes.
- A buffer with unsaved changes prompts before reconciliation.
- Accepting disk changes should attempt a merge.
- If a safe merge is unavailable, the buffer is preserved and the user receives
  an explicit conflict or overwrite decision.

Git and ordinary editor workflows own acceptance, rollback, and history. The
plugin does not implement accept, needs-changes, safe-revert, or patch-ownership
layers. Iteration is another contextual message in the same session.

## Neovim interaction surface

The first release exposes four globally mappable actions:

- add context immediately;
- add context with a local instruction;
- open the current context view;
- open the session picker.

Sending work happens from the context view. Session prompting, transcript
inspection, cancellation, permissions, and detail inspection are buffer-local
actions in the relevant session view.

Runtime failures follow Neovim conventions: `vim.notify()`, `:messages`, and
session status for user-facing failures; `:checkhealth` for configuration and
executable checks; and optional sensitive debug logs below `stdpath("state")`.

## Configuration scope

The intended first-release configuration includes:

- harness identifier: `codex` or `opencode`;
- model identifier as a string;
- default session reuse policy;
- permission presentation policy;
- keymaps;
- Snacks-backed view dimensions and transcript placement.

The plugin owns built-in launch definitions. Custom executable paths and wrapper
commands are deferred until a demonstrated need exists.

## State and compatibility

The first rewrite is memory-only. Collected context, outgoing queues, local
session indexes, and transcript caches do not persist across Neovim restarts.
Session discovery and history come from the harness after reconnecting.

This is a clean implementation, not a migration. The old commands,
configuration, persistence format, buffer names, compatibility aliases, task
state machine, review decisions, change tracker, and revert system are not part
of the new public contract.

Claude Code support is deferred until after the first release.

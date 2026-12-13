# Product behavior and pre-release scope

This document describes the behavior implemented by the current pre-release.
Potential future work is identified explicitly and is not part of the public
contract.

## Product definition

`acp.nvim` is a Neovim-native ACP client for collecting code context, sending
frozen contextual messages to reusable or isolated harness sessions, and
inspecting those sessions through a concise transcript.

It is not a task manager, a Git abstraction, a review-decision system, or a
general-purpose chat interface.

## Primary workflow

The current pre-release implements this primary workflow:

1. Mark one interval of code as context.
2. Mark another interval with its own local instruction.
3. Open a context view and inspect the complete working set.
4. Stage the contexts needed for the next message.
5. Write one overall instruction.
6. Send under the configured policy or choose an existing workspace session.
7. Follow a human-facing transcript through completion.

## Context working set

A context is evidence for a future message, not an edit boundary. It contains:

- a file-backed buffer path and a live line range tracked by an extmark;
- source text captured from the current buffer when sending begins;
- an optional local instruction;
- Neovim diagnostics that overlap the selected lines when sending begins.

Context capture is linewise. In normal mode it captures the cursor line; in
visual mode it captures the selected lines. Contexts remain visible in loaded
source buffers through signs and virtual text attached to their extmarks.

The context view combines the useful parts of `git status` and
`git commit --verbose`:

- contexts are staged or unstaged individually;
- stage-all and unstage-all operations are available;
- contexts can be removed, reordered, inspected, and opened at their source;
- a separate editable pane holds the overall instruction while the selected
  context's source and local instruction remain in a read-only preview.

Sending succeeds atomically from the user's perspective: the overall
instruction and staged contexts are frozen into an immutable queued message,
then those staged contexts are removed from the working set. Unstaged contexts
remain. If enqueueing fails, no contexts are removed.

## Sessions, messages, and queues

The harness is authoritative for session identity and history. The plugin does
not maintain a parallel task or review history.

A queued message contains the overall instruction, composed prompt, canonical
workspace, and frozen contexts with their local notes and diagnostics. Harness,
model, and session policy come from plugin configuration and are applied during
connection, session setup, or enqueueing rather than duplicated in the message.
Messages waiting in one session run first-in, first-out. Pending messages are
immutable and cancellable; they are not editable or reorderable.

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
exits or, by default, after every session remains idle for five minutes.

This ownership boundary is isolated in the implementation. A future external
daemon could provide cross-instance or exit-surviving sessions, but none is
implemented by the current pre-release.

## Session picker and detail

The top-level picker is intentionally small. It lists the selected harness's
sessions across working directories with their reported directory and current
local status. Its primary actions are opening an attached session and loading
available history. New sessions are created by sending work under the
configured session policy.

Session detail presents the interaction stream:

- user messages and coherent agent responses are prominent;
- the currently active operation is shown while a session is running;
- a completed turn shows its total tool-call count;
- plans are compact and update in place;
- the header shows the reported model, context window usage, and optional
  token counts from the latest prompt response;
- successful tool details, raw tool input/output, and thoughts remain hidden;
- failed tool titles and permission requests are prominent;
- session, workspace, and connection state appear in the view header;
- raw ACP traffic is neither transcript content nor logged by this release.

Changed files and diffs are rendered only when the harness supplies structured
session data for them. The plugin does not infer that the repository's current
Git diff belongs to a particular current or historical session.

## Permissions

Permission requests are handled directly in Neovim. By default a focused
permission selector opens automatically. In notification mode, Neovim notifies
the user and `p` in the corresponding session transcript opens the pending
request.

The client presents exactly the choices supplied by the harness. It does not
invent approval scopes, persist decisions, or implement separate permission
rules in the current pre-release.

## Buffer reconciliation

Harnesses work against files, so disk content is authoritative.

- A loaded, unmodified buffer refreshes automatically only when a structured ACP
  diff's new text matches the file on disk.
- A loaded buffer with unsaved changes offers merge, keep-buffer, and explicit
  reload choices under the same condition.
- Merge uses Git's three-way merge when Git is available.
- A failed, unavailable, or conflicting merge preserves the unsaved buffer.

Git and ordinary editor workflows own acceptance, rollback, and history. The
plugin does not implement accept, needs-changes, safe-revert, or patch-ownership
layers. Iteration is another contextual message in the same session.

## Neovim interaction surface

The current release exposes five globally mappable actions:

- add context immediately;
- add context with a local instruction;
- remove contexts intersecting a line range;
- open the current context view;
- open the session picker.

Sending work happens from the context view. Transcript inspection, active-turn
cancellation, queued-message cancellation, and permission responses are
buffer-local actions in the relevant session view.

Runtime failures follow Neovim conventions: `vim.notify()`, `:messages`, and
session status for user-facing failures; `:checkhealth` for configuration and
executable checks. Protocol logging is not implemented by this release.

## Configuration scope

The implemented configuration includes:

- harness identifier: `codex` or `opencode`;
- model identifier as a string;
- default session reuse policy;
- permission presentation policy;
- keymaps;
- Snacks-backed view dimensions and transcript placement.

The optional `command` list replaces the selected harness's complete launch
command, including any wrapper arguments. ACP capability checks still apply.

## State and compatibility

The current release is memory-only. Collected context, outgoing queues, local
session indexes, and transcript caches do not persist across Neovim restarts.
Session discovery and history come from the harness after reconnecting.

No compatibility or migration layer is provided for earlier prototypes. Their
commands, configuration, persistence format, buffer names, task state machine,
review decisions, change tracker, and revert system are not part of the current
public contract.

Claude Code support is not implemented and remains a future scope decision.

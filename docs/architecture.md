# Current architecture

This document describes the implemented architecture of the current
pre-release. It is not a roadmap for unimplemented features.

## Principles

1. The harness owns sessions, history, permissions, and session-attributed
   change data.
2. The plugin owns ephemeral context collection, client-side message queues,
   Neovim presentation, and one process connection per configured harness.
   Sessions and reuse bindings below that connection are keyed by canonical
   workspace.
3. Context is evidence, not an edit boundary.
4. Queued messages are immutable snapshots.
5. Capabilities control features; harness names only control launch definitions.
6. Rendering consumes normalized domain events, never raw JSON-RPC messages.
7. The current release is memory-only and contains no compatibility or migration
   layer.

## Layers

```text
Neovim commands and buffer-local actions
                │
                ▼
context store ─ application coordinator ─ session registry/queues
                │                              │
                │                              ▼
                │                       normalized transcript
                │                              ▲
                ▼                              │
         prompt composition              ACP protocol client
                                               │
                                               ▼
                                JSON-RPC + stdio process transport
```

Dependencies point downward. Transport does not know ACP method names. Protocol
code does not render buffers. UI modules invoke application actions; generated
lists, previews, and transcripts are read-only projections, while dedicated
input and instruction buffers capture user text.

## Implemented module boundaries

```text
config
  defaults, validation, harness/model/session/permission/keymap settings

harnesses
  codex and opencode built-in launch definitions

transport/process
  vim.system lifecycle, stdin, stdout, stderr, exit

transport/framing
  newline buffering and independent malformed-line recovery

transport/jsonrpc
  generic correlation, requests, notifications, incoming requests,
  cancellation, timeout, close

protocol/client
  initialize, negotiated capabilities, session methods, permission routing

permissions
  pending requests, serialized selectors, per-session counts and cancellation

context/store
  ephemeral contexts, staging, ordering, removal, source annotations

context/prompt
  immutable ACP content for one queued message

sessions/manager
  harness sessions, discovery, attachment, default and explicit-target FIFO
  queues, and idle lifecycle

sessions/transcript
  normalized messages, current activity, plans, tool count, diffs, failures

ui/context
  Snacks workbench with context list, source preview, and instruction buffers

ui/dashboard
  Snacks picker over attached and available sessions

ui/session
  concise transcript and queue detail hosted by Snacks.win

ui/snacks
  required Snacks presentation dependency boundary

buffers/reconcile
  disk-authoritative refresh and explicit handling of unsaved buffers

health
  Neovim, configuration, and executable checks
```

## Domain records

### Context

```text
id, buffer, extmark, path, start line, end line,
local instruction, staged flag, changedtick at collection
```

The extmark is live editor state and tracks the line range while the buffer is
loaded. Sending snapshots the current range, source text, source hash, local
instruction, and diagnostics overlapping the range into a separate
frozen-context record.

### Queued message

```text
id, instruction, composed prompt, canonical workspace, frozen contexts
```

Queue membership or the session's active slot owns message lifecycle. Completed
turn results and failures remain in the harness transcript rather than a second
local task history.

### Session

```text
id, canonical workspace, status, connection state, queue, active message,
transcript, config options, reported model,
optional discovered session information and error
```

The registry may contain provider-discovered sessions that are not attached.
Only attached or newly created sessions have local queues and live transcripts.
Discovery is connection-wide: `session/list` omits ACP's optional workspace
filter. A discovered session's reported workspace is authoritative when loading
it and remains independent from the directory in which the picker was opened.

### Transcript projection

```text
messages keyed by message id
tool calls keyed by toolCallId
current activity
reported context usage and optional prompt token counts
total tool-call count
current plan
structured diffs supplied by the harness
attention state
```

## Lifecycle

### Connection

```text
disconnected → starting → initializing → ready → disconnected
                              └───────→ failed
```

First interaction starts the connection. User operations cancel a scheduled
idle disconnect. The manager schedules another disconnect after connection,
discovery, attachment, or prompt work settles and every attached session is
idle. The default delay is five minutes and `VimLeavePre` stops the connection.

The process launch directory is incidental connection configuration. Canonical
workspace is carried on each workspace-sensitive ACP request and is the key for
reuse; it is never inferred from the process cwd after setup. Session discovery
is global to the connection and deliberately does not apply ACP's optional
`cwd` filter.

Connection shutdown marks session attachments detached but preserves canonical
workspace reuse bindings. Before dispatch, detached sessions are restored with
negotiated `session/resume` or `session/load`. Load replay is idempotent by
`messageId` and `toolCallId`; unsupported continuity is an explicit error.

### Reused-session message

```text
stage contexts → freeze message → connect/create/reattach reusable session
→ enqueue → remove staged contexts → prompt turn → next queued message
```

### Explicit-session message

```text
stage contexts → freeze message → discover matching-workspace sessions
→ select or cancel → attach selected session if needed
→ enqueue FIFO → remove staged contexts → prompt turn
```

Selection does not consume context. Only a successful enqueue does. A selected
session must have the same canonical workspace as the frozen message. Under the
reuse policy it becomes the reuse binding for subsequent workspace messages.

### Fresh-session message

```text
stage contexts → freeze message → connect/create dedicated session
→ enqueue → remove staged contexts → prompt turn
```

Different fresh sessions may run concurrently. One session runs one prompt turn
at a time.

## Rendering rules

UI buffers render complete state deterministically. Incremental ACP events
first mutate normalized state and then schedule a render. Tool updates replace
the previous state for their identifier.

The ordinary session view shows messages, current activity, plans, permission
attention, failures, a completed tool-call count, and harness-provided unified
diffs. Tool details, thoughts, and raw input/output remain hidden. Raw JSON-RPC
is never transcript content.

## Testing strategy

- Unit tests cover framing, JSON-RPC, capability checks, configuration, context
  staging, prompt snapshots, queue semantics, and transcript normalization.
- UI tests use real headless Neovim buffers, extmarks, mappings, commands,
  existing named buffers, and repeated setup calls.
- Integration tests launch a bundled fake ACP subprocess through `vim.system()`.
  Deterministic fake clients exercise session creation, model selection,
  history replay, permissions, queues, cancellation, and rendered buffers.
- Tests never require a real harness installation or network access.
- Every behavior-changing commit adds a regression test that fails without the
  change.

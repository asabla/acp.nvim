# Rewrite architecture

## Principles

1. The harness owns sessions, history, permissions, and session-attributed
   change data.
2. The plugin owns ephemeral context collection, client-side message queues,
   Neovim presentation, and one process connection per configured harness.
3. Context is evidence, not an edit boundary.
4. Queued messages are immutable snapshots.
5. Capabilities control features; harness names only control launch definitions.
6. Rendering consumes normalized domain events, never raw JSON-RPC messages.
7. The first release is memory-only and contains no compatibility or migration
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
code does not render buffers. UI modules invoke application actions and render
read-only projections of state.

## Planned modules

```text
config
  defaults, validation, harness/model/session/permission/keymap settings

harnesses
  codex, claudecode, and opencode built-in launch definitions

transport/process
  vim.system lifecycle, stdin, stdout, stderr, exit

transport/framing
  newline buffering and independent malformed-line recovery

transport/jsonrpc
  generic correlation, requests, notifications, incoming requests,
  cancellation, timeout, close

protocol/client
  initialize, negotiated capabilities, session methods, permission routing

context/store
  ephemeral contexts, staging, ordering, removal, source annotations

context/capture
  visual/line ranges, optional notes, Tree-sitter/LSP enrichment

context/prompt
  immutable ACP content for one queued message

sessions/registry
  harness sessions, active state, discovery, attachment, idle lifecycle

sessions/queue
  immutable FIFO messages per session and cancellation

sessions/transcript
  normalized messages, current activity, plans, tool count, diffs, failures

ui/context
  status/commit-style context buffer

ui/dashboard
  harness and available-session list

ui/session
  concise transcript and queue detail

ui/permission
  focused handling of harness-provided permission choices

buffers/reconcile
  disk-authoritative refresh and explicit handling of unsaved buffers

health
  Neovim, configuration, and executable checks
```

## Domain records

### Context

```text
id, path, range, captured_text, local_instruction,
staged, extmark, diagnostics, symbol, created_at
```

The extmark is live editor state. `captured_text` and enrichment are refreshed
when the context is staged for a message, then frozen in the message snapshot.

### Queued message

```text
id, instruction, frozen_contexts, harness, model,
project_root, session_policy, state, enqueued_at
```

Message states are limited to `queued`, `running`, `completed`, `failed`, and
`cancelled`. They describe delivery/turn lifecycle, not review decisions.

### Session

```text
id, harness, cwd, title, state, queue, active_message,
transcript, config_options, last_activity
```

The registry may contain provider-discovered sessions that are not attached.
Only attached or newly created sessions have local queues and live transcripts.

### Transcript projection

```text
messages keyed by message id
tool calls keyed by toolCallId
current activity
total tool-call count
current plan
structured diffs supplied by the harness
usage and model metadata
attention state
```

## Lifecycle

### Connection

```text
disconnected → starting → initializing → ready → stopping → disconnected
```

First interaction starts the connection. Any protocol traffic or user action
updates `last_activity`. The idle timer stops a ready connection only after all
attached sessions are idle and no activity has occurred for five minutes.
`VimLeavePre` stops every connection.

### Reused-session message

```text
stage contexts → freeze/enqueue → remove staged contexts
→ create/attach session if needed → prompt turn → next queued message
```

### Fresh-session message

```text
stage contexts → freeze/enqueue → remove staged contexts
→ create dedicated session → prompt turn
```

Different fresh sessions may run concurrently. One session runs one prompt turn
at a time.

## Rendering rules

UI buffers render complete state deterministically. Incremental ACP events
first mutate normalized state and then schedule a render. Tool updates replace
the previous state for their identifier.

The ordinary session view shows messages, current activity, plans, permission
attention, failures, and a completed tool-call count. Tool details, thoughts,
raw input/output, and structured diffs are secondary actions. Raw JSON-RPC is
never transcript content.

## Testing strategy

- Unit tests cover framing, JSON-RPC, capability checks, configuration, context
  staging, prompt snapshots, queue semantics, and transcript normalization.
- UI tests use real headless Neovim buffers, extmarks, mappings, commands, and
  module reloads.
- End-to-end tests launch a bundled fake ACP subprocess through `vim.system()`,
  create sessions, select models, stream events, request permission, queue
  messages, cancel turns, and inspect rendered buffers.
- Tests never require a real harness installation or network access.
- Every behavior-changing commit adds a regression test that fails without the
  change.

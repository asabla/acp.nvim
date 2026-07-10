# AGENTS.md

## Purpose

This repository contains a Neovim plugin for interacting with coding agents through the Agent Client Protocol, ACP.

The plugin is intended to provide:

* code-range annotations with attached instructions
* immediate execution of instructions against selected code
* persistent task queues
* ACP session discovery and navigation
* permission handling
* change review and safe rollback
* support for multiple ACP-compatible agents

Initial agent targets:

* OpenCode
* Codex through an ACP adapter

Claude Code support is outside the current scope.

The plugin is not primarily a general-purpose chat interface. Prioritize code-oriented workflows, task execution, session management, and review.

## Working principles

Before making changes:

1. Read this file completely.
2. Inspect the repository structure.
3. Read relevant implementation files and tests.
4. Check the current Git status.
5. Identify existing conventions before introducing new ones.
6. Summarize the intended implementation approach.

Do not begin by creating speculative abstractions. Extend the existing design where it is sound.

Keep changes small, coherent, and independently verifiable.

## Source control requirements

Commit work frequently.

Each commit must represent one coherent, validated change. Examples include:

* add JSON-RPC message framing
* add ACP initialization support
* add session state model
* add anchor persistence
* add queue state transitions
* add session picker
* add safe change detection

Do not combine unrelated refactoring, features, tests, and documentation in one large commit.

Before every commit:

1. Review `git status`.
2. Review the complete diff.
3. Confirm no unrelated files are included.
4. Run the relevant formatter, static checks, and tests.
5. Fix failures before committing.
6. Ensure generated, temporary, secret, or machine-specific files are excluded.
7. Use a descriptive commit message.

Never commit:

* failing tests
* knowingly broken intermediate states
* debug logging left unintentionally enabled
* credentials, tokens, environment dumps, or secrets
* editor swap files
* temporary fixtures outside the test structure
* unrelated user changes

Do not rewrite, squash, amend, reset, or remove existing commits unless explicitly instructed.

Do not use destructive Git commands such as:

```text
git reset --hard
git clean -fd
git checkout -- .
git restore .
```

Do not discard changes that were present before the current task.

Recommended commit message style:

```text
feat(transport): add JSON-RPC request correlation
fix(queue): preserve pending tasks after cancellation
test(anchor): cover duplicate range restoration
docs: document session resume behavior
refactor(protocol): separate framing from ACP methods
```

At the end of the task, report every commit created.

## Validation requirements

Validation is part of implementation, not a final cleanup step.

Verification is mandatory for every change, without exception. Do not report work as complete or create a commit until the changed behavior has been exercised and its result has been inspected. A passing unrelated test suite is not sufficient evidence.

Every implementation change must include or update a regression test that would fail before the change and pass afterward. For Neovim commands, mappings, buffers, windows, persistence, or other user-facing state, also perform a smoke test of the actual user workflow. Where relevant, that smoke test must cover module reloads, existing named buffers, and state persisted by an earlier plugin version rather than testing only a clean process.

Documentation-only changes must still be checked with the narrowest relevant validation, including a complete diff review and `git diff --check`.

Validate after each meaningful change rather than waiting until the entire task is complete.

Use the narrowest relevant check first, followed by the broader suite when appropriate.

Typical sequence:

1. Run tests for the modified module.
2. Run related integration tests.
3. Run formatting and static analysis.
4. Run the complete test suite before finishing.
5. Perform a manual Neovim smoke test when behavior affects commands or UI.

When a validation command fails:

1. Read the complete failure.
2. Determine whether the failure was introduced by the current change.
3. Fix the underlying issue.
4. Run the failing check again.
5. Run adjacent tests that could be affected.
6. Do not commit until validation succeeds.

Do not weaken or delete tests merely to obtain a passing result.

If a required validation tool is unavailable, report:

* the command attempted
* why it could not run
* which alternative checks were performed
* what remains unverified

## Implementation cadence

Use this loop throughout the task:

```text
inspect
design a small change
implement
add or update tests
validate
review diff
commit
repeat
```

A feature should normally be split into multiple commits when it contains separately testable layers.

For example, ACP transport work may be divided into:

1. process wrapper
2. JSONL framing
3. generic JSON-RPC handling
4. ACP initialization
5. session creation
6. prompt streaming
7. transcript rendering
8. documentation

Do not defer all commits until the end.

## Project architecture

Preserve clear separation between these concerns:

* subprocess lifecycle
* JSON message framing
* generic JSON-RPC
* ACP protocol methods and capabilities
* agent configuration
* session management
* task and queue state
* persistence
* Neovim buffer integration
* UI rendering
* change detection and review

Generic JSON-RPC code must not depend on ACP method names.

Protocol handling must not depend on UI buffers.

Task queues must not depend on provider-specific behavior.

Provider-specific modules should primarily define launch configuration and documented compatibility behavior.

Prefer capability checks over provider-name checks.

Avoid code such as:

```lua
if provider == "codex" then
  -- assume a capability
end
```

Prefer:

```lua
if connection.capabilities.session_list then
  -- use session/list
end
```

Provider-specific handling is acceptable only when required by a documented difference or an isolated compatibility issue.

## Expected module boundaries

The repository may evolve, but the intended responsibilities are:

```text
config
  configuration defaults, validation, and merging

transport/process
  subprocess lifecycle, stdin, stdout, stderr, and exit handling

transport/framing
  newline-delimited message buffering and extraction

transport/jsonrpc
  generic requests, responses, notifications, errors, and timeouts

protocol
  ACP methods, data structures, capabilities, and lifecycle behavior

agents
  agent launch definitions and compatibility metadata

sessions
  session creation, loading, resuming, prompting, cancellation, and indexing

tasks
  anchors, task state, queue execution, attempts, and persistence

permissions
  permission requests and session-scoped decisions

review
  baselines, change detection, patches, diff navigation, and safe reversal

ui
  Neovim buffers, windows, input, status, queue, transcript, and review views
```

Do not create circular dependencies between these layers.

## Lua and Neovim conventions

Use Lua and standard Neovim APIs.

Prefer `vim.system()` for ACP subprocess management.

Do not add compatibility layers for Neovim versions that do not provide required APIs. Document the minimum supported Neovim version.

Use:

* local modules
* explicit state ownership
* clear lifecycle methods
* Lua annotations where they improve comprehension
* buffer-local commands and mappings where appropriate
* namespaces for extmarks
* scratch buffers for generated views

Avoid:

* global mutable state
* hidden side effects during `require`
* starting agent processes during `setup()`
* monkey-patching Neovim APIs
* unnecessary external dependencies
* blocking calls on the UI thread
* large unstructured modules

`setup()` should validate and store configuration. It must not launch an agent.

Public APIs should be small and intentional.

## Error handling

Invalid operations must produce actionable errors.

Examples include:

* unknown agent
* malformed command configuration
* missing executable
* connection already running
* prompt sent before initialization
* prompt sent without a session
* unsupported ACP capability
* malformed protocol message
* expired request
* stale code anchor
* invalid queue state transition
* unsafe revert attempt

Do not silently ignore protocol errors or invalid states.

Errors shown to users should explain:

* what failed
* relevant agent, session, task, or file
* whether the operation can be retried
* what action the user should take

Internal error objects should retain enough context for tests and logs.

## Logging

Keep protocol logs disabled or minimal by default.

Logs can contain:

* source code
* tool inputs
* file paths
* commands
* environment details
* agent responses

Do not log secrets or complete environments.

When debug logging is enabled:

* store logs below Neovim’s state directory
* separate stderr from protocol traffic
* include timestamps
* make log retention bounded or configurable
* document the sensitivity of transcript and protocol logs

Never treat stderr as ACP protocol output.

## ACP transport rules

ACP communication uses JSON-RPC messages transported as newline-delimited JSON.

The transport must handle:

* one message split across multiple stdout chunks
* multiple messages in one stdout chunk
* empty lines
* malformed lines
* a malformed line followed by later valid messages
* incoming requests from the agent
* incoming notifications
* responses arriving out of order
* process termination with pending requests
* cancellation
* request timeouts

Do not assume one callback contains one complete message.

A malformed message must not corrupt parsing of later complete lines.

Request IDs must be unique within a connection.

Pending requests must be removed on:

* successful response
* error response
* timeout
* cancellation
* connection shutdown
* process exit

## ACP capability rules

Capabilities are negotiated during initialization.

Treat absent capabilities as unsupported.

Do not advertise client capabilities that have not been implemented.

In particular, do not advertise:

* filesystem access
* terminal access
* session listing
* session loading
* session resumption
* rich content support

unless the corresponding implementation is complete and tested.

Features must be gated by negotiated capabilities.

Unsupported operations should fail clearly and should not be emulated through undocumented provider internals.

## Agent configuration

Agent commands must be configurable.

Expected shape:

```lua
require("acp_nvim").setup({
  agents = {
    opencode = {
      command = { "opencode", "acp" },
    },
    codex = {
      command = {
        "npx",
        "-y",
        "@agentclientprotocol/codex-acp",
      },
    },
  },
  default_agent = "opencode",
})
```

Do not assume these commands are installed during tests.

Automated tests must use fake ACP processes or fixtures.

Do not download dependencies during the test suite.

## Session behavior

A connection may own multiple sessions.

Keep connection state separate from session state.

Sessions should track:

* provider
* ACP session ID
* working directory
* status
* active prompt
* transcript events
* capabilities used
* pending permission request
* local metadata
* timestamps

Session operations must support capability-gated:

* creation
* prompt execution
* cancellation
* listing
* loading
* resuming

Loading and resuming are different operations:

* loading may replay transcript history
* resuming reconnects to the session without requiring replay

Do not conflate them.

## Transcript behavior

Transcripts are event streams, not plain concatenated text.

Retain event distinctions for:

* user messages
* agent text
* plans
* tool calls
* tool results
* permission requests
* warnings
* errors
* completion events

Rendering may simplify these events, but storage and internal APIs should preserve their types.

Avoid duplicating transcript events when restoring cached or provider-supplied history.

## Code anchors

Code instructions may refer to a selected range.

Use extmarks while a buffer is loaded.

Persistent anchors should include:

* file path
* start and end position
* selected text hash
* limited selected text or identifying content
* context before and after the range
* buffer changedtick when captured

Do not rely only on line numbers.

Anchor restoration should attempt:

1. original position
2. nearby exact match
3. full-file exact match
4. context-based disambiguation

If restoration is not reliable, mark the anchor stale.

Never execute a stale task automatically.

Unsaved buffer content is authoritative while the buffer is loaded.

Do not require users to save before creating or executing an anchored task.

## Task state

Task states should be explicit and validated.

Expected states include:

```text
draft
queued
blocked
running
waiting_permission
needs_review
completed
failed
cancelled
stale
```

Define allowed state transitions centrally.

Invalid transitions must return an error.

Do not update task status from arbitrary UI modules.

Every execution attempt should have a separate run record.

Retries must preserve previous attempt history.

## Queue behavior

The initial queue implementation is sequential.

Only one editing task may run in a working tree at a time.

Default behavior:

```lua
queue = {
  concurrency = 1,
  failure_policy = "pause",
  review_policy = "after_each",
  session_policy = "new_per_task",
}
```

Queue dispatch must pause when:

* the user pauses it
* the active task fails
* a task becomes stale
* a permission request is unresolved
* review is required under `after_each`
* a safety conflict is detected

Cancellation of one task must not corrupt other queued tasks.

Dependencies should be represented even before a graph UI exists.

Tasks with incomplete dependencies should remain blocked.

## Prompt construction

Construct task prompts in a dedicated module.

Include:

* user instruction
* target file
* target range
* selected code
* useful nearby context
* intersecting diagnostics when available
* relevant constraints
* request to run appropriate tests
* request to summarize changed files and tests

Do not build prompts in UI modules.

Use in-memory buffer content when available.

Keep prompts provider-independent unless a documented compatibility layer requires otherwise.

## Persistence

Store plugin state below:

```lua
vim.fn.stdpath("state") .. "/acp-nvim/"
```

Use per-project state where appropriate.

Persistence must support:

* atomic writes
* schema versions
* corruption detection
* safe migration
* migration backups
* task attempt history
* session index
* review decisions

Do not persist:

* secrets
* tokens
* complete environment dumps
* session-scoped permission approvals
* unnecessary full repository content

Keep persisted source excerpts limited to what is necessary for anchor restoration.

Persistence modules must be testable without opening UI windows.

## Permission handling

Permission requests must remain visible and explicit.

Display:

* requesting agent
* session
* operation
* command or tool
* working directory
* affected files where available
* rationale where available

Initial decisions may include:

* allow once
* allow for current session
* deny
* deny and cancel task

Do not implement global automatic approval.

Do not automatically approve destructive or security-sensitive actions.

Session-scoped permission decisions must be cleared when the session ends.

## Change tracking

Do not trust agent-reported file changes as authoritative.

Capture a baseline before task execution.

For Git repositories, consider:

* HEAD
* staged diff
* unstaged diff
* untracked files
* pre-existing user changes
* relevant file hashes

For non-Git repositories, use bounded file snapshots or hashes.

After execution, detect actual changes and compare them with agent-reported metadata.

Do not scan arbitrarily large directory trees without limits.

Do not overwrite unsaved Neovim buffers automatically.

Surface buffer and disk divergence as a conflict.

## Revert safety

Never use `git reset --hard`.

Never discard pre-existing changes.

Automatic reversal is allowed only when the plugin can prove that no later user or task changes will be overwritten.

Prefer reversing a task-specific patch when safe.

When safety cannot be established:

* refuse automatic reversal
* list conflicting files
* preserve all current changes
* provide a manual resolution path

Safety takes priority over convenience.

## UI conventions

Generated views should generally use normal or scratch Neovim buffers.

Prefer deterministic, testable buffer rendering over deeply nested floating interfaces.

Use floating windows primarily for focused input or confirmation.

UI modules should render state; they should not own protocol or queue logic.

Provide buffer-local actions where practical.

Do not impose default mappings unless the project explicitly adopts that policy.

All mappings must be configurable.

## Tests

Tests must not require real OpenCode or Codex installations.

Use fake ACP servers, fixture repositories, and isolated state directories.

Tests should cover both successful and failure paths.

Important areas include:

* partial JSON framing
* multiple JSON messages per chunk
* malformed messages followed by valid messages
* JSON-RPC correlation
* timeouts
* cancellation
* process exit cleanup
* capability negotiation
* session state
* task state transitions
* extmark movement
* anchor restoration
* stale anchors
* persistence corruption
* sequential queues
* queue pause and resume
* permission transitions
* dirty worktree preservation
* actual change detection
* safe and unsafe reversal
* transcript restoration
* duplicate event prevention

Tests must clean up subprocesses, temporary repositories, buffers, windows, and state directories.

Avoid timing-sensitive sleeps when deterministic synchronization is possible.

## Documentation

Update documentation with every user-visible behavior change.

Document:

* installation
* minimum Neovim version
* configuration
* supported agents
* commands
* mappings
* queue behavior
* session behavior
* permission behavior
* persistence
* security considerations
* limitations
* test commands

Examples must reflect the current public API.

Do not document unimplemented functionality as available.

## Scope control

Do not add features that are explicitly outside the current task.

Potential future features include:

* Claude Code support
* parallel queue execution
* Git worktrees
* automatic commits
* task graph visualization
* cross-agent review
* global permission rules
* full chat interfaces
* editor-managed ACP terminals and filesystems

Leave extension points where reasonable, but do not implement speculative functionality.

## Dependency policy

Prefer standard Neovim APIs and small internal modules.

Before adding a dependency, determine:

* whether Neovim already provides the required behavior
* whether the dependency is actively maintained
* whether it is required at runtime or only for development
* whether it complicates installation
* whether the behavior can remain optional

Picker integrations must remain optional.

Do not add an async framework without a demonstrated need.

## Refactoring policy

Refactor when required to support the current feature safely.

Avoid unrelated cleanup.

When significant refactoring is necessary:

1. add or confirm characterization tests
2. make the structural change
3. validate behavior
4. commit the refactor separately
5. implement the new behavior in a later commit

Do not mix broad renaming with new functionality unless inseparable.

## Completion report

At the end of every task, provide:

* implementation summary
* files changed
* design decisions
* commands added or changed
* tests added
* validation commands run
* validation results
* commits created
* known limitations
* remaining risks or unverified behavior

Also include the final output of:

```text
git status --short
```

The working tree should be clean unless there is a clearly explained reason.

## Definition of done

A task is done only when:

* the requested behavior is implemented
* relevant tests exist
* relevant tests pass
* formatting and static checks pass
* documentation is updated
* the complete diff has been reviewed
* changes are divided into coherent commits
* no unrelated user changes were modified
* the final working tree state is reported

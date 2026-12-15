# Runtime architecture

[Documentation index](index.md)

ClaudeKit’s Swift driver connects native app tools to the official Claude Code agent loop. A [single pin](../HarnessDemo/ThirdParty/claude-code.json) selects the release and SHA-256 digest for each executable.

On an iPhone, the harness runs inside the app process. The phone sends live requests directly to Claude. The optional [remote job service](remote-execution.md) has a separate API and deployment.

```mermaid
flowchart LR
    App[SwiftUI application] --> Runtime[AgentRuntime actor]
    Runtime --> Store[App projection store]
    Runtime --> Recovery[Recovery receipts]
    Runtime --> Driver[Official harness adapter]
    Driver <--> CLI[Claude Code session]
    CLI <--> Claude[Claude service]
    CLI --> Transcript[Official transcripts and login]
    Driver --> Approval[Native approval presenter]
    Approval --> Tools[Swift tool executors]
    Tools --> Driver
```

## SDK modules

Apps import `ClaudeKit`, which re-exports the core API and the default harness adapter. Internally, `ClaudeKitCore` contains the runtime contracts and `ClaudeKitHarness` depends on that core, avoiding a circular dependency.

Imports do not launch the host. Constructing the default configuration creates its driver and storage directories; calling `runtime.restore()` opens the harness and restores account state.

## Ownership boundaries

The harness owns account authentication, provider requests, tool iteration and model conversation state. Swift owns app-facing threads/messages, tool schemas/executors, approval presentation, policy enforcement and output validation/storage.

On iOS the app links `CKIsh`. The interpreter hosts a Linux ARM64 environment in the app process. Each open session has a guest process, protocol pipes and its own lifecycle. The interpreter starts one Claude Code session at a time to avoid failures during concurrent initialization. The startup queue advances on the first control response, cancellation, failure or a 30-second timeout. Initialized sessions can run turns and wait for approvals concurrently. Sessions belonging to the same profile share a workspace, configuration and cache. The host app PID identifies the iOS process. The guest PID identifies a session inside the interpreter.

On Apple silicon Macs a Node process hosts the protocol adapter and starts the native macOS Claude Code binary. On both platforms the SDK assembles packaged executable parts and checks their SHA-256 against the [release pin](harness-updates.md). iOS fixture mode starts a temporary Swift Messages endpoint on loopback. Claude Code handles model orchestration and tool requests even when a fixture supplies the model replies.

## Execution and commit

An execution reserves its thread, freezes request policy and obtains a session driver. It materializes lazy history if needed, persists app input for ordinary turns, then opens/resumes the harness. Native calls pass through approval and executor boundaries.

The adapter observes final results and, for persistent turns, waits for confirmation of the final assistant transcript entry. Typed output must finish validation before app output commit. The app then persists the assistant/output/usage projection and emits completion. Streaming events precede this durable boundary.

Independent threads can run simultaneously. Writes are serialized in submission order so an older snapshot cannot finish after a newer one and overwrite it. A failed write requires restoration. This is not a distributed transaction across the provider, transcript filesystem and app database.

## Durability boundaries

A tool side effect can complete before model output or app persistence fails. Cancellation cannot roll it back. Durable recovery therefore excludes tool effects. Remote receipts also distinguish interrupted work from completed results; neither subsystem promises exactly-once inference.

Database projection stores, memory records and output codecs are currently ClaudeKit implementations. Shared memory/storage libraries with CodexKit are a potential future extraction, not an existing dependency or compatibility guarantee.

# SDK integration

[Documentation index](index.md)

## Requirements and package selection

The local package targets iOS 18+ and macOS 14+. Its default harness supports arm64 iPhones, arm64 iOS simulators and Apple silicon Macs. On iOS the app embeds the iSH interpreter and Claude Code. The app runs independently of a Mac or application server. Live requests still require a network connection to Claude.

### Install a version with SwiftPM

The [published SDK](https://github.com/timazed/ClaudeKit/tags) is **0.1.0-alpha.1**. That tag includes the previous embedded runtime. No tag has been published with the new iSH runtime. Use the [local package](#develop-from-a-checkout) to build the current SDK.

For the first alpha, add these entries to your manifest.

```swift
// In dependencies
.package(url: "https://github.com/timazed/ClaudeKit.git", exact: "0.1.0-alpha.1")

// In your app target’s dependencies
.product(name: "ClaudeKit", package: "ClaudeKit"),
.product(name: "ClaudeKitUI", package: "ClaudeKit")
```

Xcode’s **Add Package Dependencies** accepts the same URL and exact version. A tag fixes the runtime resources that ship with that version. See [SwiftPM releases](swiftpm-releases.md) for the packaging and verification steps.

### Develop from a checkout

Use an Apple silicon Mac with Xcode, Git and Python 3.9+ with pip and venv. Use the Node version in `.nvmrc` for desktop tests. Run bootstrap before Xcode resolves the local package.

```sh
git clone https://github.com/timazed/ClaudeKit.git
cd ClaudeKit
bash Scripts/bootstrap-library.sh
open LibraryDemo/LibraryDemo.xcodeproj
```

Bootstrap builds `Vendor/CKIsh.xcframework`, stages the two [pinned executables](../HarnessDemo/ThirdParty/claude-code.json) and prepares the demo. The iOS app contains the Linux ARM64 musl executable and its guest filesystem. The native macOS executable belongs to the macOS runtime target. See [harness updates](harness-updates.md) for checksum verification and build details.

In Xcode, add this directory as a local Swift package. Link `ClaudeKit` and, for the supplied UI presenters, `ClaudeKitUI`. Add `ClaudeKitSQLite` or `ClaudeKitRealm` only when choosing that persistence adapter.

## Runtime ownership

Retain one runtime for the app/account lifetime. Importing `ClaudeKit` makes the initializer that creates the driver available. Importing the module does not start the harness; `runtime.restore()` explicitly opens it. Developers do not load a driver manually.

```swift
import ClaudeKit
import ClaudeKitUI

@MainActor
func makeRuntime(approvals: ApprovalInbox,
                 signIn: ClaudeSignInCoordinator) throws -> AgentRuntime {
    try AgentRuntime(configuration: .init(
        approvalPresenter: approvals,
        stateStore: FileRuntimeStateStore(),
        signInPresenter: signIn,
        baseInstructions: "Be helpful and concise.",
        turnTimeout: 300,
        maximumToolCalls: 128,
        maximumParallelToolCalls: 4
    ))
}
```

Retain the presenters too. The app must render their browser and approval state; constructing them does not present UI. See [authentication](authentication.md) and the [demo implementation](../LibraryDemo/Sources/DemoModel.swift).

Call `restore()` before creating conversations. It prepares/loads app state and opens the harness to discover the current account. If `currentSession()` is nil, start interactive sign-in. Restoration is an exclusive lifecycle operation; finish active work first.

Use the `driver:` configuration initializer only for custom integrations or tests. Custom drivers must provide `makeSessionDriver()` for independent concurrent turns; returning nil explicitly limits that driver to one session.

## Harness options

Use `harness: .init(storageDirectory: directory)` to select a profile per account. On iOS the driver derives a profile identifier from the directory path and stores the guest workspace, configuration and cache under Application Support. Keep the path stable across launches and keep app projection and recovery stores separate.

On macOS, pass `nodeExecutable: URL(fileURLWithPath: "/absolute/path/to/node")` in the harness configuration. Node hosts the local protocol adapter, which launches the native Claude Code process. A macOS app supplies its own `ClaudeSignInPresenting` implementation because `ClaudeSignInBrowser` is iOS-only.

`harness: .init(authentication: .fixture)` runs the pinned harness against the deterministic local model fixture. It is a test mode, not a logged-in Claude account or a general-purpose offline model.

## Application lifecycle

Register tools while idle, restore, sign in if needed, then create/select a thread and start work. Consume each event stream exactly once. Keep handles for cancellation. At shutdown or account switching, cancel and await active work before disconnecting. Repeatedly constructing runtimes for view redraws can create competing state ownership and unnecessary sessions.

Read [messaging](messaging.md) for execution lifetime and [persistence](persistence.md) for durable state ownership.

# Verification

[Documentation index](index.md)

## Unmodified Claude Code 2.1.346 on a physical iPhone

On 15 December 2026, [Linux Lab](../Prototypes/StandaloneLinux/README.md) passed three checks on iPhone Duo. The CLI reported 2.1.346 and its SHA-256 matched Anthropic’s Linux ARM64 musl release. ClaudeKit’s Swift driver completed a local fixture turn with one Swift tool call, a text event and a matching final response. In a separate launch the driver obtained an official HTTPS authorization URL with an S256 PKCE challenge. The verifier checked each app process ID. The Mac only built, installed, launched and collected reports. Completed login, live inference and account persistence remain unverified.

## Historical checks for Claude Code 2.1.337 and 2.1.346

On 14 December 2026, all 34 Swift tests passed on macOS with each harness using local fixtures. Both the adapted 2.1.337 harness and the [optional native 2.1.346 process](harness-updates.md#native-macos-development) completed the A → B → A session test with two approved tools per new conversation and no repeated calls on resume. Five JavaScript tests and eight updater tests passed.

The embedded 2.1.337 harness passed all seven LibraryDemo UI tests on an iPhone 17e simulator. The unsigned iPhone build succeeded. The sign-in check covered the browser and cancellation. Completed account login and live inference remain unverified for this pin.

### Earlier iPhone test

On 15 December 2026, the adapted 2.1.337 harness ran on a physical iPhone Duo in the same process as LibraryDemo. NodeMobile 18.19.1 ran with JIT disabled. The local Messages API fixture supplied responses for two conversations with four Swift tool calls. A fresh app process resumed the original thread with zero repeated tool calls. The Mac handled building, installation, launch and report collection only. The app contained the harness, fixture and tools.

## Claude Code 2.1.330

On 23 November 2026, the bootstrapped SDK passed 34 Swift tests with harness fixtures enabled on macOS using Node 24.14.0. The four JavaScript tests, eight updater tests, and desktop A → B → A worker session check passed. The sign-in smoke test verified the official PKCE URL and loopback callback.

On an iPhone 17e simulator running iOS 26.5, the embedded NodeMobile 18.19.1 host completed two conversations with four native tool calls, then resumed the first conversation after an app restart with zero repeated calls. All seven LibraryDemo UI cases passed together. An earlier run timed out during harness startup in the typed-output case. That case passed three consecutive targeted runs and the final full run. The separate AssistantRuntimeDemoApp project also passed its fixture tool loop and restart check on the same simulator. The unsigned iPhone device build succeeded. Physical hardware, completed account login, and live inference remain unverified for this pin.

## Standalone iPhone verification

After bootstrap, connect an unlocked development iPhone and use its UDID from `xcrun devicectl list devices`.

```sh
python3 Scripts/verify-standalone.py YOUR_IPHONE_UDID
```

The [verifier](../Scripts/verify-standalone.py) installs a separately signed app with bundle ID `ai.claudekit.demo.standalone`. It compares each report with the device launch PID and the pinned Linux ARM64 musl executable checksum, then verifies the thread ID across restarts. This check uses no account credentials.

## Reproduce local checks

Run these commands from the repository root on an Apple silicon Mac.

```sh
python3 -m unittest discover -s Tests/HarnessUpdates -v
bash Scripts/bootstrap-library.sh
CLAUDEKIT_RUN_HARNESS_TESTS=1 CLAUDEKIT_NODE="$(command -v node)" swift test
node Tests/HarnessIntegration/worker-sessions.cjs
node --test Tests/RuntimeJS/*.test.cjs RemoteServer/*.test.mjs
xcodebuild -project LibraryDemo/LibraryDemo.xcodeproj -scheme LibraryDemo \
  -destination 'platform=iOS Simulator,id=YOUR_ARM64_SIMULATOR_ID' test
xcodebuild -project LibraryDemo/LibraryDemo.xcodeproj -scheme LibraryDemo \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild -scheme ClaudeKitRealm \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

Select an available simulator ID; do not copy an evidence-machine UUID blindly. Without the harness environment flag, integration tests are skipped. An unsigned device build checks compilation/linking, not installation or execution on hardware.

## What each layer establishes

| Layer | Coverage |
| --- | --- |
| Swift unit/store tests | Policies, cancellation, typed validation/commit, recovery, SQLite/Realm, memory, concurrent runtime state |
| Official-harness fixtures | Real CLI orchestration against a deterministic local Messages endpoint |
| JavaScript tests | Desktop runtime checks, remote scheduler/retry and HTTP receipt behavior |
| Simulator UI tests | Browser cancellation, native approvals, turn cancellation, restart, typed formats and recovery replay |
| Physical/live qualification | Account refresh, live model behavior, resource pressure, remote deployment and APNs |

Earlier recorded baseline: 40 Swift tests, four JavaScript tests and six simulator UI tests passed, with device and Realm simulator builds passing. These counts describe the **19 October 2026 implementation verification**, not a test automatically rerun whenever this guide is edited.

See the [detailed result report](verification-pending.md) and [source/log manifest](../LibraryDemo/Evidence/parity-verification-2026-10-19/manifest.json). The older report filename is retained for existing links. Earlier evidence directories remain historical.

## Before shipping a new harness version

The [automatic update process](harness-updates.md) checks official releases daily and proposes compatible, tested updates as draft PRs.

Verify provenance/hash and supported architecture first, then run fixture suites and the demo acceptance checks. Qualify real account refresh, live steering/search ordering and memory use with concurrent sessions separately. For remote work, test live generation/session continuation and production TLS/APNs in the intended account/deployment.

Do not infer those external guarantees from passing fixture tests. Image generation is outside the implementation and verification scope.

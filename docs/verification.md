# Verification

[Documentation index](index.md)

## Unmodified Claude Code 2.1.347 on a physical iPhone

On 15 December 2026, the existing [LibraryDemo](../LibraryDemo/README.md) app ran Claude Code 2.1.347 in its own process on a physical iPhone 16 Pro Max. The verifier matched the Linux ARM64 musl executable’s SHA-256 against the pin and checked the app process ID. Two local fixture conversations made four Swift tool calls. A fresh app process resumed the original thread with zero repeated calls. The Mac built, installed and launched the app and collected the reports. Completed account login and live inference remain unverified.

LibraryDemo passed all seven UI tests on an arm64 iPhone 17e simulator with the default SDK. These covered approval and denial, the demo gallery, two conversations and process restart, sign-in browser cancellation, request modes and structured recovery.

A clean consumer resolved a local SwiftPM test tag, completed A → B → A with four Swift tool calls and restored A in a new process with no repeated tool calls. This test did not publish a release.

The macOS SDK passed the Swift suite with fixture tests enabled. The native worker check completed A → B → A with four approved tool calls and no repeated calls on resume. Five JavaScript tests and nine updater tests passed.

[Earlier verification reports](https://github.com/timazed/ClaudeKit/blob/d5bd1ab12c750c3a09dd9fdaaf27869ebf32d4b1/docs/verification.md) cover the previous runtime.

## Standalone iPhone verification

After bootstrap, connect an unlocked development iPhone and use its UDID from `xcrun devicectl list devices`.

```sh
python3 Scripts/verify-standalone.py YOUR_IPHONE_UDID
```

The [verifier](../Scripts/verify-standalone.py) uses the existing LibraryDemo target and bundle ID `ai.claudekit.demo`. The fixture uses separate state and note files. After a successful check, the verifier opens LibraryDemo in normal mode. It compares each report with the device launch PID and the pinned Linux ARM64 musl executable checksum, then verifies the thread ID across restarts. This check uses no account credentials.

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

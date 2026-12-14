# ClaudeKit Demo

[Documentation index](../docs/index.md)

LibraryDemo uses the local `ClaudeKit` and `ClaudeKitUI` package products. The default driver runs the [pinned Claude Code executable](../HarnessDemo/ThirdParty/claude-code.json) through iSH inside the iOS app. You can use the app without a companion Mac or remote worker. Live conversations need internet access. The published SwiftPM alpha predates this integration.

## Demo gallery

<table>
  <tr>
    <td align="center"><a href="../docs/images/demo/01-sign-in.png"><img src="../docs/images/demo/01-sign-in.png" width="170" alt="ClaudeKit demo: welcome"></a><br>Welcome</td>
    <td align="center"><a href="../docs/images/demo/03-tool-approval.png"><img src="../docs/images/demo/03-tool-approval.png" width="170" alt="ClaudeKit demo: approve a tool"></a><br>Approve a tool</td>
    <td align="center"><a href="../docs/images/demo/04-completed-reply.png"><img src="../docs/images/demo/04-completed-reply.png" width="170" alt="ClaudeKit demo: saved plan"></a><br>Saved plan</td>
    <td align="center"><a href="../docs/images/demo/06-reply-formats.png"><img src="../docs/images/demo/06-reply-formats.png" width="170" alt="ClaudeKit demo: reply formats"></a><br>Reply formats</td>
    <td align="center"><a href="../docs/images/demo/07-structured-result.png"><img src="../docs/images/demo/07-structured-result.png" width="170" alt="ClaudeKit demo: validated json"></a><br>Validated JSON</td>
  </tr>
</table>

Plan a Saturday in Sydney, review a native note tool, and receive a validated JSON itinerary. Captured on an iPhone 17 Pro simulator running iOS 27.0 on 24 October 2026. The demo uses labelled local sample responses with the real embedded harness and native tools.

See [capture details and reproduction](../docs/images/demo/README.md) and [SDK integration](../docs/sdk-integration.md).

## Build and run

```sh
bash Scripts/bootstrap-library.sh
open LibraryDemo/LibraryDemo.xcodeproj
```

Run these commands from the repository root. Select **LibraryDemo**, choose an arm64 iPhone or iOS simulator, and run. The project targets iOS 18+, uses automatic signing, and has no special memory entitlements. Change the development team if using a different Apple account.

The app is named **ClaudeKit Demo**, bundle ID `ai.claudekit.demo`. It is separate from **Harness Lab** and its existing credentials.

1. Tap **Sign in with Claude** and complete the official flow in the private authentication browser. The harness receives its automatic callback. Closing or cancelling the browser ends the entire login attempt; a new attempt starts a fresh private browser session.
2. Tap **New conversation**.
3. Send the prefilled request to write and read a note.
4. Approve each native tool call. The response streams into the conversation.
5. Create a second conversation, switch back, and ask about the first conversation. Relaunch the app to check restoration.
6. Choose **Reply format**: Text, JSON (`{ "answer": "…" }`), JSON Lines (1–10 answer records), or XML (`<answer>…</answer>`). JSONL/XML support native tools; their typed events are delivered from the final result when tools are available. Image controls are excluded from this demo pass.
7. Enable **Use saved preferences** to retrieve matching memories; ask Claude to remember a preference to exercise the memory tools. Writes require approval. **Allow web search** opts into up to three live searches for any reply format.
8. While a text turn is active, edit the composer and use **Add follow-up** to queue steering. Usage appears after completion.
9. **Recoverable JSON** saves a frozen request and its operation ID. **Resume / replay receipt** resumes it, or displays a completed receipt without another model call. Stop cancels the task; failed retries remain subject to cooldown/budget.
10. Enable **Ephemeral request** for a fresh turn without conversation history or transcript persistence. Its reply is shown temporarily and is not saved to the thread. Tools can still have side effects.
11. **Sign out** removes the harness login. Model selection applies to new conversations.

**Deny** prevents a tool from running. **Stop turn** dismisses a pending approval and interrupts the execution. The demo's tools access its own `demo-note.txt` and scoped saved preferences.

## Deterministic verification

Choose a launch mode in **Edit Scheme → Run → Arguments**.

| Arguments | Behavior |
| --- | --- |
| none | Real Claude-account sign-in and model service |
| `--fixture` | Interactive demo using the official harness with local sample replies |
| `--fixture --verify` | Automatically approve demo tools and verify A → B → A in one app process |
| `--fixture --verify-parity` | Verify image input, JSON output, ephemeral turns, memory, and logout on the embedded harness |
| `--fixture --verify-formats` | Verify JSON Lines, XML and replay of a recovery receipt |
| `--fixture --verify-resume` | After a process restart, restore A without calling native tools again |

The automated verifier writes `Documents/library-proof.json` and `Documents/library-resume.json`. It checks conversation recall, distinct A/B contents, tool counts and the iOS app process ID. The interpreter assigns a separate guest process ID to the CLI. Fixture and account modes use separate harness profiles and app state stores. See [physical iPhone verification](../docs/verification.md#standalone-iphone-verification) for the automated device run.

On an Apple silicon Mac, run the package suite with Node from `.nvmrc`.

```sh
CLAUDEKIT_RUN_HARNESS_TESTS=1 \
CLAUDEKIT_NODE="$(command -v node)" \
swift test
```

The macOS Node adapter launches the native Claude Code process. The environment flag enables integration tests using the official executable. iOS uses the Linux ARM64 musl build of the same release.

Run UI tests on a selected arm64 simulator.

```sh
xcodebuild -project LibraryDemo/LibraryDemo.xcodeproj \
  -scheme LibraryDemo \
  -destination 'platform=iOS Simulator,id=YOUR_SIMULATOR_UDID' \
  -derivedDataPath LibraryDemo/build test
```

The UI suite uses fixture mode for tool/session tests. Its sign-in test opens the official account flow and cancels it; use a simulator without an existing login for that test. It does not enter credentials or submit real model requests.

## Files to start with

- [DemoModel.swift](Sources/DemoModel.swift): runtime setup, tool registration, streaming, and session verification.
- [LibraryDemoApp.swift](Sources/LibraryDemoApp.swift): chat, private authentication browser, and approval UI.
- [LibraryDemoUITests.swift](Tests/LibraryDemoUITests.swift): device UI acceptance tests.
- [Evidence](Evidence/README.md): recorded results and their limits.

See [verification results](../docs/verification.md) and the [feature matrix](../docs/feature-parity.md). Remote jobs, APNs, Realm and concurrent sessions have separate library or server examples.

# Release ClaudeKit through SwiftPM

A ClaudeKit tag identifies a Swift SDK version. The [Claude Code pin](../HarnessDemo/ThirdParty/claude-code.json) identifies the executable version included in that SDK. The published **0.1.0-alpha.1** tag predates the iSH integration. No new version has been published for this checkout. Use a [local package](sdk-integration.md#develop-from-a-checkout) to try the development runtime.

## Test a release candidate

Run the **SwiftPM release** workflow on `main`, choose an unused version and leave **Publish** unchecked. The workflow prepares a fresh clone. A packaging commit adds the iSH XCFramework, the guest filesystem and the verified executable parts for iOS and macOS. A separate consumer project resolves the exact tag and runs a fixture conversation and process-restart check on an iPhone simulator.

To reproduce locally, start from a committed checkout on an Apple silicon Mac with Xcode, an arm64 iOS simulator, Git, Python 3.9+ with pip and venv, and the Node version in `.nvmrc`. The version below is an example local tag.

```sh
candidate="$(mktemp -d)/ClaudeKit"
version=0.1.0-alpha.2
bash Scripts/prepare-spm-release.sh "$version" "$candidate"
python3 Scripts/verify-spm-release.py "file://$candidate" "$version"
```

## Publish

The tag distributes the packaged runtime to everyone with read access. Review [Anthropic’s product conditions](https://code.claude.com/docs/en/legal-and-compliance), applicable agreements and the [third-party dependencies](../HarnessDemo/ThirdParty/README.md) before distributing the CLI, interpreter and guest files.

When ready, run the workflow on `main` with **Publish** checked. It pushes the exact tag that passed the consumer test. Existing versions cannot be overwritten by the workflow. Consumers can then select that version in Xcode or specify it in `Package.swift`. [Install the package](sdk-integration.md#install-a-version-with-swiftpm)

# Official harness updates

[Documentation index](index.md)

The [release pin](../HarnessDemo/ThirdParty/claude-code.json) selects one Claude Code version and a SHA-256 digest for each platform. The checkout uses Anthropic’s unmodified executables. The SDK and LibraryDemo share that pin. Updating it does not publish a [SwiftPM release](swiftpm-releases.md).

| Platform | Executable | How it runs |
| --- | --- | --- |
| iPhone and arm64 iOS simulator | `linux-arm64-musl` | iSH interprets the Linux executable inside the iOS app process |
| Apple silicon Mac | `darwin-arm64` | A local Node adapter launches the native executable |

## Prepare a checkout

Run `bash Scripts/bootstrap-library.sh` on an Apple silicon Mac with Xcode, Git and Python 3.9+ with pip and venv. Select the Node version in `.nvmrc` for desktop tests.

1. The [installer](../Scripts/harness-update.py) verifies the executables against the pin. The [guest preparation script](../Scripts/EmbeddedLinux/prepare-guest.py) verifies an Alpine archive and selects the Linux loader, shell, certificates and supporting files.
2. Bootstrap stages the executables in 64 MiB parts with a copy of the pin in each platform’s resources. The SDK reassembles each executable and checks its digest before use.
3. The [interpreter build](../Scripts/EmbeddedLinux/build-ish.sh) checks out a fixed iSH revision, applies the repository’s filesystem changes and builds `Vendor/CKIsh.xcframework`. Its build tools use a Python virtual environment.
4. Bootstrap generates the LibraryDemo Xcode project. Resolve the local Swift package after this step.

## Standalone iPhone development

Open `LibraryDemo/LibraryDemo.xcodeproj` and choose an arm64 iPhone or simulator. The default SDK transport runs the Linux executable locally. Each session has its own guest process and protocol pipes. Use `--fixture` to test with deterministic replies and Swift tools. Live requests go to Claude over the network.

Run [standalone iPhone verification](verification.md#standalone-iphone-verification) to check the app process, release digest, native tools and conversation recovery.

## Native macOS development

Pass an absolute `nodeExecutable` in the [harness configuration](sdk-integration.md#harness-options). The SDK prepares the native executable from its macOS resources. To use an existing copy, set `CLAUDEKIT_NATIVE_CLI` to an absolute path with the same pinned SHA-256. The macOS process runs with the host user’s permissions.

## Check an upstream release

The [scheduled workflow](../.github/workflows/harness-update.yml) checks the official npm `latest` tag daily at 21:23 UTC and supports manual runs. To inspect a release locally, run the first command. Run the second only when you want to update the working copy.

```sh
python3 Scripts/harness-update.py check
python3 Scripts/harness-update.py check --write-candidate --report /tmp/harness-update.json
```

For a newer release, the updater reads Anthropic’s release manifest and requires both binaries. A missing platform produces a `blocked` report and leaves the pin unchanged. The default exit code for this condition is 2. Scheduled checks use `--allow-blocked` to record the blocker and skip qualification. Invalid metadata, checksums and unexpected network errors fail the check.

After updating a candidate, rebuild the assets and run the [verification suite](verification.md#reproduce-local-checks). The workflow runs desktop fixture tests and iOS builds before proposing a draft PR. The [pull request workflow](../.github/workflows/verify.yml) tests the checked-in pin. Verify simulator and physical-device behavior separately, including sign-in, transcript recovery, account refresh and resource use.

If repository settings prevent GitHub Actions from opening a PR, the workflow saves the qualified branch and adds a comparison link to the run summary. Open that link to create the PR. Reruns reuse an identical branch and stop if its contents have changed. Other GitHub errors fail the workflow.

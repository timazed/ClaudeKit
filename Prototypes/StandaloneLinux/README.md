# Linux Lab

Linux Lab runs the same official Claude Code Linux ARM64 musl executable as [LibraryDemo](../../README.md) in the iPhone app process. The Mac is needed to build and install the development app. After installation, the phone runs the harness independently. Live responses still require a connection to Anthropic.

The SwiftUI app uses ClaudeKit’s `ClaudeCodeDriver` with an experimental transport. The transport verifies the CLI’s SHA-256 on the phone and launches it through the [iSH ARM64 interpreter](https://github.com/OpenMinis/ish-arm64/tree/8a61cd5d3a6e226d6a56cfd556123b8658225f69). It exchanges stream-json messages over local pipes. The interpreter implements guest system calls and runs ARM64 instructions inside the iOS process. The executable itself is unchanged. The local ClaudeKitHarness package provides both the guest files and the CKIsh XCFramework. Linux Lab uses its own transport to test the interpreter and login handshake separately from LibraryDemo.

## Build for a physical iPhone

Use an Apple silicon Mac, Xcode, Python 3.9 or later, Git and a network connection. Select a development team in Xcode if the checked-in team is unavailable. Run the following from the repository root.

```sh
bash Scripts/bootstrap-library.sh
cd Prototypes/StandaloneLinux
python3 scripts/generate-project.py
open LinuxLab.xcodeproj
```

Bootstrap verifies the pinned executable, stages the package resources and builds the interpreter for arm64 iPhone and Apple silicon simulator. Linux Lab itself targets a physical iPhone.

Select an arm64 iPhone running iOS 18 or later and run the LinuxLab scheme. Tap **Sign in with Claude**. The CLI creates the authorization request, manages the callback and stores its own account state under the app’s private guest home. The app presents the browser. It has no API key entry field. Use only your own account and review [Anthropic’s authentication and product conditions](https://code.claude.com/docs/en/legal-and-compliance) and any separate agreement before distribution.

This development prototype supports one ephemeral text session per launch. It does not implement conversation switching, transcript restoration, sign-out UI or general app tools in live mode. The test tool is available only during the fixture check. Restart the app to start a new session. Linux Lab has its own app identifier, `ai.claudekit.linuxlab`, and does not share the LibraryDemo profile.

## Verify without signing in

From this folder, after preparation, use the physical device identifier from `xcrun devicectl list devices`.

```sh
python3 scripts/verify-phone.py YOUR_IPHONE_UDID
```

The verifier installs the app and checks a fresh process ID for each launch. It checks the exact CLI version output, then runs a local Messages API fixture. The fixture requests a Swift tool through ClaudeKit. It returns the final text only after receiving the tool's random test value. The app checks both the text event and final result. The last test requests an HTTPS login URL and checks the S256 PKCE challenge in an isolated profile without opening a browser. The script then launches the normal app.

## Inputs and distribution

- Anthropic’s release manifest lists the Linux ARM64 musl binary. The [shared pin](../../HarnessDemo/ThirdParty/claude-code.json) supplies the version and SHA-256 to [prepare-guest.py](scripts/prepare-guest.py), which generates the constants for [GuestTransport.swift](Sources/GuestTransport.swift).
- The guest uses the musl loader, BusyBox shell, CA certificates and basic configuration from [Alpine Linux 3.21.3](https://dl-cdn.alpinelinux.org/alpine/v3.21/releases/aarch64/). The preparation script checks the archive checksum and copies only selected files.
- [build-ish.sh](scripts/build-ish.sh) pins the interpreter revision and tools. [realfs.patch](scripts/realfs.patch) maps file ownership and memory devices inside the private filesystem. [ck_ish.c](scripts/ck_ish.c) connects host pipes, the resolver and the guest process lifecycle. See the interpreter’s [license](https://github.com/OpenMinis/ish-arm64/blob/8a61cd5d3a6e226d6a56cfd556123b8658225f69/LICENSE.md) and [iOS terms](https://github.com/OpenMinis/ish-arm64/blob/8a61cd5d3a6e226d6a56cfd556123b8658225f69/LICENSE.IOS).
- Downloaded assets and built libraries are excluded from Git. This is a local development target. Review all redistribution, source and notice requirements before packaging it. The Linux Lab app is separate from the ClaudeKit SwiftPM products.

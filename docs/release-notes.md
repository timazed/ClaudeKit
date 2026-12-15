# ClaudeKit 0.1.0-alpha.2

This development alpha brings the official Claude Code 2.1.347 executable to the existing LibraryDemo and Swift SDK. Check [published tags](https://github.com/timazed/ClaudeKit/tags) for availability.

- On arm64 iPhones and arm64 simulators, iSH runs the Linux ARM64 executable inside the app. Live model requests need internet access. No companion Mac is required.
- On Apple silicon Macs, a Node adapter starts the native macOS executable.
- The SDK verifies the executable before launch. Separate sessions can run concurrently after initialization.

## Upgrade

Follow [SwiftPM installation](sdk-integration.md#install-a-version-with-swiftpm). The minimums are iOS 18 or macOS 14 and Swift tools 6.0. The package includes both executables. Allow extra disk space for the download and the reconstructed executable.

**Back up app data before upgrading.** The new iOS runtime uses a separate profile. Previous credentials and Claude Code transcripts do not migrate automatically. Plan to sign in again and verify conversation history before rollout.

## Qualification

See [verification](verification.md) for physical phone and simulator coverage. Tests use local model responses. Completed account sign-in and live inference remain unverified. Review [third-party notices](../ThirdPartyNotices/README.md) before distribution.

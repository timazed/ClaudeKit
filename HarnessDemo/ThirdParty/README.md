# Runtime provenance

[claude-code.json](claude-code.json) pins one official Claude Code release and the SHA-256 of each platform executable. [The updater](../../Scripts/harness-update.py) checks npm and Anthropic’s native release manifest. Bootstrap verifies the downloads and splits the executables into package resources. The SDK checks the reassembled bytes before launch.

The iOS runtime uses the [pinned iSH fork and local patch](../../Prototypes/StandaloneLinux/scripts/build-ish.sh) and [selected Alpine files](../../Prototypes/StandaloneLinux/scripts/prepare-guest.py). Review the applicable Claude Code distribution agreement and open-source license and source distribution obligations before shipping.

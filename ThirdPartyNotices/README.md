# Runtime sources and notices

SwiftPM release tags include these materials at the repository root. Keep them available when distributing the runtime. Review licensing for the combined application before distribution.

- Claude Code is an unmodified Anthropic executable. See [platform digests](../HarnessDemo/ThirdParty/claude-code.json) and your distribution agreement.
- The release includes `ish-source.tar.gz` from [OpenMinis iSH](https://github.com/OpenMinis/ish-arm64/tree/8a61cd5d3a6e226d6a56cfd556123b8658225f69), archived before patching. See [license](ish-LICENSE.md), [iOS terms](ish-LICENSE.IOS), [GPLv3](GPL-3.0-only.txt) and [GPLv2](GPL-2.0-only.txt). The [build script](../Scripts/EmbeddedLinux/build-ish.sh), filesystem patch and C bridge reproduce the changes to filesystem ownership, devices, memory accounting and guest lifecycle.
- The [guest installer](../Scripts/EmbeddedLinux/prepare-guest.py) selects files from Alpine Linux 3.21.3 aarch64. The [Alpine recipes](alpine-recipes.tar.gz) contain source files, build configuration and patches from the package revisions below. Release tags include the original BusyBox and CA certificate archives alongside the recipes.

| Package | License | Alpine aports revision |
| --- | --- | --- |
| BusyBox 1.37.0-r12 | GPL-2.0-only | [9c49608](https://github.com/alpinelinux/aports/tree/9c49608930ef6a9936750e9e39edec56b3db9cd5/main/busybox) |
| alpine-baselayout 3.6.8-r1 | GPL-2.0-only | [5f0cd78](https://github.com/alpinelinux/aports/tree/5f0cd7890349e7fe11128478ac506c709805224d/main/alpine-baselayout) |
| ca-certificates-bundle 20241121-r1 | [MPL-2.0](MPL-2.0.txt) and MIT | [707ff77](https://github.com/alpinelinux/aports/tree/707ff77afebd8ef5bd60f3a5dd1b08f8c480f531/main/ca-certificates) |
| musl 1.2.5-r9 | [MIT and notices](musl-COPYRIGHT) | [efd4d5d](https://github.com/alpinelinux/aports/tree/efd4d5df7be0ea48d98512671f676fc5ceb14899/main/musl) |

#!/bin/bash
# Build the ARM64 interpreter for iPhone and Apple silicon simulator. Keep downloads
# and intermediate products outside the app's bundled resources.
set -euo pipefail
scripts="$(cd "$(dirname "$0")" && pwd)"
out="${1:-$scripts/../Artifacts}"
vendor="${2:-$scripts/../../../Vendor}"
mkdir -p "$vendor"
vendor="$(cd "$vendor" && pwd)"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
work="$(mktemp -d "$out/build-ish.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
revision=8a61cd5d3a6e226d6a56cfd556123b8658225f69

# Always isolate git apply from any checkout surrounding the build directory.
git init --quiet "$work"
if [[ -n "${ISH_SOURCE:-}" ]]; then
    git -C "$ISH_SOURCE" archive "$revision" | tar -xf - -C "$work"
else
    git -C "$work" fetch --quiet --depth=1 https://github.com/OpenMinis/ish-arm64.git "$revision"
    git -C "$work" checkout --quiet --detach "$revision"
fi
cd "$work"
git apply "$scripts/realfs.patch"

tools="${ISH_TOOLS:-$out/ish-tools}"
if [[ -z "${ISH_TOOLS:-}" ]]; then
    python3 -m venv "$tools"
    "$tools/bin/pip" install 'meson==1.11.2' 'ninja==1.13.2' 'ziglang==0.13.0'
fi
# The emulated kernel's VDSO is an ELF image. Apple's clang targets Linux
# but needs a separate ELF linker for just that image.
cat > "$work/ld.lld" <<'LINK'
#!/bin/sh
exec python3 -m ziglang ld.lld "$@"
LINK
chmod +x "$work/ld.lld"
export PATH="$work:$tools/bin:$PATH"
mkdir -p headers
cp "$scripts/../Sources/ck_ish.h" headers
cat > headers/module.modulemap <<'MODULE'
module CKIsh {
    header "ck_ish.h"
    link "sqlite3"
    link "resolv"
    export *
}
MODULE

build_slice() {
local slice="$1" target="$2"
local sdk="$(xcrun --sdk "$slice" --show-sdk-path)"
mkdir -p "$slice"
cat > ios-cross.ini <<CROSS
[binaries]
c = 'clang'
ar = 'ar'
[host_machine]
system = 'darwin'
cpu_family = 'aarch64'
cpu = 'aarch64'
endian = 'little'
[built-in options]
c_args = ['-target','$target', '-isysroot','$sdk']
c_link_args = ['-target','$target', '-isysroot','$sdk']
[properties]
needs_exe_wrapper = true
CROSS
meson setup build-"$slice" --cross-file ios-cross.ini -Dguest_arch=arm64 --buildtype=release
ninja -C build-"$slice"
flags=(-target $target -isysroot "$sdk")
clang "${flags[@]}" -std=gnu11 -O3 -DGUEST_ARM64=1 -DENGINE_ASBESTOS=1 -DLOG_HANDLER_DPRINTF=1 \
    -I. -Ibuild-"$slice" -I"$scripts/../Sources" -c "$scripts/ck_ish.c" -o ck_ish.o
# ck_ish includes kernel/init.c to access its file-descriptor helper.
objects=()
for object in build-"$slice"/libish.a.p/*.o; do
    [[ "$object" == */kernel_init.c.o ]] || objects+=("$object")
done
xcrun libtool -static -o "$slice/libCKIsh.a" ck_ish.o "${objects[@]}" build-"$slice"/libish_emu.a build-"$slice"/libfakefs.a
# Fail the build if the app-to-guest ownership translation was skipped.
nm -u "$slice/libCKIsh.a" > "$slice/imports"
grep -q '_geteuid$' "$slice/imports"
cat > link-test.c <<'CHECK'
#include "ck_ish.h"
int main(void) { return ck_ish_run(0,0,0,0,0,0,0,0); }
CHECK
clang "${flags[@]}" -I"$scripts/../Sources" link-test.c "$slice/libCKIsh.a" -lsqlite3 -lresolv -o link-test
}
build_slice iphoneos arm64-apple-ios18.0
build_slice iphonesimulator arm64-apple-ios18.0-simulator
xcodebuild -create-xcframework \
    -library "$work/iphoneos/libCKIsh.a" -headers "$work/headers" \
    -library "$work/iphonesimulator/libCKIsh.a" -headers "$work/headers" \
    -output "$work/CKIsh.xcframework"
ditto "$work/CKIsh.xcframework" "$vendor/CKIsh.xcframework"

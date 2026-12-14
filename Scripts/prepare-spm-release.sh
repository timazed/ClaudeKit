#!/bin/bash
# Create a local, consumer-ready version tag in a new clone. Never pushes a ref.
set -euo pipefail
if [[ $# != 2 || ! $1 =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-(alpha|beta|rc)\.(0|[1-9][0-9]*))?$ ]]; then
  echo 'Usage: prepare-spm-release.sh VERSION NEW_DIRECTORY (e.g. 0.1.0-alpha.1)' >&2
  exit 2
fi
root="$(cd "$(dirname "$0")/.." && pwd)"
version="$1"
destination="$2"
if [[ -e "$destination" ]]; then
  echo 'Choose a new directory for the local release repository.' >&2
  exit 1
fi
source_commit="$(git -C "$root" rev-parse HEAD)"
git clone --quiet --no-local --no-tags "$root" "$destination"
git -C "$destination" switch --quiet --detach "$source_commit"
(
  cd "$destination"
  ISH_SOURCE_ARCHIVE="$PWD/ThirdPartyNotices/ish-source.tar.gz" bash Scripts/bootstrap-library.sh
  # Source archives match the checksums in Alpine's pinned APKBUILD recipes.
  cd ThirdPartyNotices
  curl -fsSL --retry 3 https://busybox.net/downloads/busybox-1.37.0.tar.bz2 -o busybox-1.37.0.tar.bz2
  curl -fsSL --retry 3 https://distfiles.alpinelinux.org/distfiles/v3.21/ca-certificates-20241121.tar.bz2 -o ca-certificates-20241121.tar.bz2
  shasum -a 256 --check <<'CHECKSUMS'
3311dff32e746499f4df0d5df04d7eb396382d7e108bb9250e7b519b837043a4  busybox-1.37.0.tar.bz2
6ef7bc56cc0e0b307d99a3c494119686091cc1d4ad08986d68aa089dd00c7788  ca-certificates-20241121.tar.bz2
CHECKSUMS
  cd ..
  git add --force -- ThirdPartyNotices Vendor/CKIsh.xcframework \
    Sources/ClaudeKitHarness/Resources/Runtime/vendor \
    Sources/ClaudeKitMacRuntime/Native/vendor
  git -c user.name=ClaudeKit -c user.email=release@users.noreply.github.com \
    commit --quiet -m "Package embedded runtime for ClaudeKit $version"
  git tag "$version"
)

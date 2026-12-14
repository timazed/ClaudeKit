#!/usr/bin/env python3
"""Stage an unmodified Linux CLI and minimal Alpine support files for a private iPhone test."""
import hashlib
import json
from pathlib import Path
import shutil
import tarfile
import tempfile
import urllib.request

BASE = Path(__file__).resolve().parents[1] / "Artifacts"
PIN = json.loads((BASE.parents[2] / "HarnessDemo/ThirdParty/claude-code.json").read_text())
VERSION = PIN["version"]
CLAUDE = PIN["platforms"]["linux-arm64-musl"]
ALPINE = "ead8a4b37867bd19e7417dd078748e2312c0aea364403d96758d63ea8ff261ea"


def checksum(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def download(url, destination, expected):
    if destination.is_file() and checksum(destination) == expected:
        return
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=BASE) as tmp:
        staged = Path(tmp) / "download"
        urllib.request.urlretrieve(url, staged)
        if checksum(staged) != expected:
            raise ValueError(f"Checksum mismatch for {url}")
        staged.replace(destination)


def main():
    BASE.mkdir(exist_ok=True)
    (BASE / "EmbeddedHarnessPin.swift").write_text(
        f'enum EmbeddedHarnessPin {{ static let version = "{VERSION}"\n'
        f'    static let digest = "{CLAUDE}" }}\n')
    guest = BASE / "guest"
    for folder in ("bin", "lib", "etc/ssl/certs"):
        (guest / folder).mkdir(parents=True, exist_ok=True)
    download(f"https://downloads.claude.ai/claude-code-releases/{VERSION}/linux-arm64-musl/claude",
             guest / "bin/claude", CLAUDE)
    archive = BASE / "alpine.tar.gz"
    download("https://dl-cdn.alpinelinux.org/alpine/v3.21/releases/aarch64/alpine-minirootfs-3.21.3-aarch64.tar.gz",
             archive, ALPINE)
    with tarfile.open(archive) as source:
        files = {m.name.removeprefix("./"): m for m in source if m.isfile()}
        for name in ("bin/busybox", "lib/ld-musl-aarch64.so.1", "etc/ssl/certs/ca-certificates.crt",
                     "etc/passwd", "etc/group", "etc/hosts"):
            target = guest / ("bin/sh" if name == "bin/busybox" else name)
            with source.extractfile(files[name]) as item, target.open("wb") as output:
                shutil.copyfileobj(item, output)
    for name in ("bin/claude", "bin/sh", "lib/ld-musl-aarch64.so.1"):
        (guest / name).chmod(0o755)
    print(f"Verified Claude Code {VERSION} for Linux ARM64 musl")


if __name__ == "__main__":
    main()

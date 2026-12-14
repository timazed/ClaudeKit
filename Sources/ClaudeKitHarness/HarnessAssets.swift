import Foundation
import CryptoKit
import ClaudeKitCore

struct HarnessAssets: Decodable {
    let version: String
    let platforms: [String: String]

    static func load(_ directory: URL) throws -> Self {
        try JSONDecoder().decode(Self.self, from: Data(contentsOf: directory.appendingPathComponent("harness-pin.json")))
    }

    static var missing: AgentRuntimeError {
        AgentRuntimeError(code: "runtime_assets_missing", message: "Run Scripts/bootstrap-library.sh to prepare Claude Code.")
    }

    // Reassemble the immutable release chunks into a private, verified executable.
    func install(from assets: URL, to target: URL, platform: String) throws -> String {
        guard let expected = platforms[platform] else { throw Self.missing }
        let fm = FileManager.default
        let parent = target.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let stage = parent.appendingPathComponent(UUID().uuidString)
        guard fm.createFile(atPath: stage.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw Self.missing }
        defer { try? fm.removeItem(at: stage) }
        let output = try FileHandle(forWritingTo: stage)
        var hash = SHA256()
        for part in try fm.contentsOfDirectory(atPath: assets.path).filter({ $0.hasPrefix("part-") }).sorted() {
            let input = try FileHandle(forReadingFrom: assets.appendingPathComponent(part))
            defer { try? input.close() }
            while let data = try input.read(upToCount: 1024 * 1024), !data.isEmpty {
                hash.update(data: data)
                try output.write(contentsOf: data)
            }
        }
        try output.close()
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == expected else {
            throw AgentRuntimeError(code: "harness_checksum", message: "Claude Code executable checksum mismatch.")
        }
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stage.path)
        guard rename(stage.path, target.path) == 0 else { throw Self.missing }
        return expected
    }
}

#if os(iOS)
@_spi(Embedded) public struct EmbeddedGuest: Sendable {
    public static func prepareLabRoot() throws -> URL { try installation.get().root }

    let root: URL
    let version: String
    let digest: String
    let workspace: String
    let config: String
    let cache: String

    private struct Installation {
        let root: URL
        let version: String
        let digest: String
    }

    private static let installation: Result<Installation, Error> = Result {
        guard let assets = Bundle.module.url(forResource: "Runtime", withExtension: nil)?.appendingPathComponent("vendor")
        else { throw HarnessAssets.missing }
        let pin = try HarnessAssets.load(assets)
        let fm = FileManager.default
        var root = URL.applicationSupportDirectory.appendingPathComponent("ClaudeKitLinux", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try root.setResourceValues(flags)
        for name in ["bin", "lib", "etc"] {
            let destination = root.appendingPathComponent(name)
            if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
            try fm.copyItem(at: assets.appendingPathComponent("guest/" + name), to: destination)
        }
        for name in ["tmp", "dev/pts", "proc", "usr/bin", "root", "workspace"] {
            try fm.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        for path in ["bin/sh", "lib/ld-musl-aarch64.so.1"] {
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent(path).path)
        }
        let digest = try pin.install(from: assets, to: root.appendingPathComponent("bin/claude"), platform: "linux-arm64-musl")
        return Installation(root: root, version: pin.version, digest: digest)
    }

    static func prepare(options: JSONValue) throws -> Self {
        let installed = try installation.get()
        guard let directory = options["configDirectory"]?.stringValue else { throw HarnessAssets.missing }
        // iOS may move the app container on upgrade. Keep session paths stable.
        let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path + "/"
        let path = URL(fileURLWithPath: directory).resolvingSymlinksInPath().path
        let key = path.hasPrefix(home) ? String(path.dropFirst(home.count)) : path
        let profile = "/profiles/" + SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        for name in ["workspace", "config", "cache"] {
            let destination = installed.root.appendingPathComponent(profile + "/" + name)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700, .protectionKey: FileProtectionType.complete])
        }
        return Self(root: installed.root, version: installed.version, digest: installed.digest,
                    workspace: profile + "/workspace", config: profile + "/config", cache: profile + "/cache")
    }
}
#endif

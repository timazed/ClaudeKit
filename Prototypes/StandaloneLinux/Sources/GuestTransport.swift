import Foundation
import CryptoKit
import ClaudeKit
@_spi(Embedded) import ClaudeKitHarness

/// One interpreter instance per app launch. All writes are serialized on the writer queue.
final class GuestTransport: ClaudeHarnessTransport, @unchecked Sendable {
    static let version = "2.1.346"
    static let digest = "316c7820a6f841eb7cffb2613ac39fe37d921d8e440a47d4b8f9c003c67ccbb5"
    private static let limit = 8 * 1024 * 1024
    private let root: URL
    private let port: UInt16?
    private let versionOnly: Bool
    private let checkLogin: Bool
    private let writer = DispatchQueue(label: "LinuxLab.GuestWriter")
    private let input = Pipe()
    private let events = AsyncThrowingStream<JSONValue, Error>.makeStream(bufferingPolicy: .bufferingOldest(512))
    private var generation: String?

    init(root: URL, port: UInt16?, versionOnly: Bool, checkLogin: Bool) {
        self.root = root
        self.port = port
        self.versionOnly = versionOnly
        self.checkLogin = checkLogin
    }

    func start(nodeExecutable: URL?) throws -> AsyncThrowingStream<JSONValue, Error> { events.stream }

    func shutdown() {
        events.continuation.finish()
        let sink = input.fileHandleForWriting
        writer.async { try? sink.close() }
    }

    func write(_ packet: JSONValue) async throws {
        try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, Error>) in
            writer.async { [self] in
                do {
                    guard let id = packet["generation"]?.stringValue else { throw Fault.protocolError }
                    switch packet["op"]?.stringValue {
                    case "open":
                        guard generation == nil, let options = packet["options"],
                              options["command"] == nil, options["apiKey"] == nil,
                              options["mode"]?.stringValue == (port == nil ? "account" : "fixture"),
                              options["ephemeral"]?.boolValue == true else { throw Fault.unsupported }
                        try launch(id, options)
                        generation = id
                    case "send":
                        guard generation == id, let message = packet["message"] else { throw Fault.protocolError }
                        var data = try JSONEncoder().encode(message)
                        guard data.count <= Self.limit else { throw Fault.protocolError }
                        data.append(10)
                        try input.fileHandleForWriting.write(contentsOf: data)
                    case "close":
                        if generation == id { try input.fileHandleForWriting.close() }
                    default: throw Fault.unsupported
                    }
                    waiter.resume()
                } catch { waiter.resume(throwing: error) }
            }
        }
    }

    private func launch(_ id: String, _ options: JSONValue) throws {
        let file = try FileHandle(forReadingFrom: root.appendingPathComponent("bin/claude"))
        defer { try? file.close() }
        var hash = SHA256()
        while let data = try file.read(upToCount: 1024 * 1024), !data.isEmpty { hash.update(data: data) }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == Self.digest else { throw Fault.checksum }
        signal(SIGPIPE, SIG_IGN)
        var env = ["HOME=/root", "PATH=/bin:/usr/bin", "TERM=dumb", "NO_COLOR=1", "SHELL=/bin/sh",
                   "TMPDIR=/tmp", "DISABLE_AUTOUPDATER=1", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1",
                   "DISABLE_TELEMETRY=1", "DISABLE_ERROR_REPORTING=1", "USE_BUILTIN_RIPGREP=0"]
        if let port {
            env += ["ANTHROPIC_BASE_URL=http://127.0.0.1:\(port)", "ANTHROPIC_API_KEY=local-fixture",
                    "CLAUDE_CONFIG_DIR=/tmp/fixture"]
        }
        if checkLogin { env.append("CLAUDE_CONFIG_DIR=/tmp/auth-check") }
        let environment = env.joined(separator: "\0") + "\0"
        var args = ["/bin/claude"]
        if versionOnly { args += ["--version"] }
        else {
            if port != nil { args += ["--bare"] }
            args += ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                     "--no-session-persistence", "--include-partial-messages", "--replay-user-messages",
                     "--permission-prompt-tool", "stdio", "--permission-mode", "default",
                     "--tools", "", "--strict-mcp-config", "--mcp-config", #"{"mcpServers":{"ios":{"type":"sdk","name":"ios"}}}"#,
                     "--setting-sources", "", "--model", options["model"]?.stringValue ?? "claude-sonnet-4-6",
                     "--system-prompt", options["instructions"]?.stringValue ?? "Answer concisely."]
        }
        let output = Pipe(), errors = Pipe()
        let handles = [input.fileHandleForReading, output.fileHandleForWriting, errors.fileHandleForWriting]
        var argv = args.map { strdup($0) }
        defer { argv.forEach { free($0) }; handles.forEach { try? $0.close() } }
        let code = ck_ish_run(root.path, Int32(args.count), &argv, environment,
                              handles[0].fileDescriptor, handles[1].fileDescriptor, handles[2].fileDescriptor, nil)
        guard code == 0 else { throw Fault.startup(code) }
        let errorReader = errors.fileHandleForReading
        DispatchQueue.global().async { while !errorReader.availableData.isEmpty {} }
        if !versionOnly {
            emit(id, .object(["type": .string("host_runtime"), "platform": .string("ios"),
                              "pid": .number(Double(ProcessInfo.processInfo.processIdentifier)),
                              "harnessVersion": .string(Self.version), "harnessSHA256": .string(Self.digest)]))
        }
        let reader = output.fileHandleForReading
        DispatchQueue.global().async { [self] in read(reader, id) }
    }

    private func emit(_ id: String, _ event: JSONValue) {
        if case .dropped = events.continuation.yield(.object(["generation": .string(id), "event": event])) {
            events.continuation.finish(throwing: Fault.protocolError)
        }
    }

    private func read(_ reader: FileHandle, _ id: String) {
        var buffer = Data()
        while true {
            let chunk = reader.availableData
            if chunk.isEmpty { events.continuation.finish(throwing: Fault.stopped); return }
            buffer.append(chunk)
            guard buffer.count <= Self.limit else { events.continuation.finish(throwing: Fault.protocolError); return }
            while let end = buffer.firstIndex(of: 10) {
                let line = Data(buffer[..<end])
                buffer.removeSubrange(...end)
                if versionOnly {
                    if String(decoding: line, as: UTF8.self) == Self.version + " (Claude Code)" {
                        emit(id, .string(Self.version))
                        events.continuation.finish()
                        return
                    }
                } else if let event = try? JSONDecoder().decode(JSONValue.self, from: line) {
                    emit(id, event)
                }
            }
        }
    }

    enum Fault: Error { case startup(Int32), checksum, protocolError, unsupported, stopped }
}

#if os(iOS) && canImport(CKIsh)
import Foundation
import ClaudeKitCore
import CKIsh

/// Each driver gets its own guest process. The interpreter shares the filesystem and
/// kernel, but the SDK protocol pipes, working directory and lifecycle are per open.
actor EmbeddedTransport: ClaudeHarnessTransport {
    private let events = AsyncThrowingStream<JSONValue, Error>.makeStream(bufferingPolicy: .bufferingOldest(512))
    private var active: EmbeddedRun?
    private var retirement: Task<Void, Never>?
    private var stopped = false

    nonisolated func start(nodeExecutable: URL?) throws -> AsyncThrowingStream<JSONValue, Error> {
        events.stream
    }

    nonisolated func shutdown() {
        events.continuation.finish()
        Task { await self.stop() }
    }

    private func stop() {
        stopped = true
        close()
    }

    private func close() {
        let old = active
        active = nil
        if let wait = old?.close() { retirement = wait }
    }

    func write(_ packet: JSONValue) async throws {
        guard !stopped else { throw CancellationError() }
        guard let id = packet["generation"]?.stringValue, !id.isEmpty else { throw EmbeddedFault.invalidPacket }
        switch packet["op"]?.stringValue {
        case "open":
            try Task.checkCancellation()
            guard let options = packet["options"] else { throw EmbeddedFault.invalidPacket }
            close()
            let run = EmbeddedRun(id: id, stream: events.continuation, options: options)
            active = run
            do {
                await retirement?.value
                guard active === run else { return }
                retirement = nil
                let guest = try await Task.detached(priority: .userInitiated) {
                    try EmbeddedGuest.prepare(options: options)
                }.value
                guard active === run else { return }
                let port = try await run.fixture?.start()
                guard active === run else { run.fixture?.stop(); return }
                await EmbeddedStartup.shared.acquire(until: run.output.initialization)
                guard active === run else { return }
                try run.launch(guest: guest, options: options, port: port)
            } catch {
                guard active === run else { return }
                close()
                throw error
            }
        case "send":
            guard let run = active, run.id == id else { return }
            guard let message = packet["message"] else { throw EmbeddedFault.invalidPacket }
            do { try await run.send(message) }
            catch {
                if active === run { throw error }
            }
        case "flush":
            guard let run = active, run.id == id else { return }
            guard let session = packet["sessionID"]?.stringValue, let uuid = packet["messageUUID"]?.stringValue,
                  let guest = run.guest else { throw EmbeddedFault.invalidPacket }
            for attempt in 0..<120 {
                if attempt > 0 { try await Task.sleep(nanoseconds: 25_000_000) }
                guard active === run else { return }
                let persisted = (try? EmbeddedTranscript(guest, session: session).contains(uuid)) == true
                if persisted || attempt == 119 {
                    run.output.emit(.object(["type": .string("host_flushed"), "persisted": .bool(persisted)]))
                    return
                }
            }
        case "close":
            if active?.id == id {
                close()
                await retirement?.value
            }
        default: throw EmbeddedFault.invalidPacket
        }
    }
}

// Simultaneous Bun CLI initialization in the shared interpreter can terminate
// one of the guests. Queue only the handshake, never a turn or an approval.
// Keep the predecessor in the chain if a waiting generation is cancelled.
private actor EmbeddedStartup {
    static let shared = EmbeddedStartup()
    private var tail: Task<Void, Never>?

    func acquire(until initialized: (stream: AsyncStream<Void>, continuation: AsyncStream<Void>.Continuation)) async {
        let previous = tail
        tail = Task {
            await previous?.value
            // Match the driver's control timeout even if a client never sends
            // initialize or a guest gets stuck before the first response.
            let deadline = Task {
                do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch { return }
                initialized.continuation.finish()
            }
            for await _ in initialized.stream {}
            deadline.cancel()
        }
        await previous?.value
    }
}

private enum EmbeddedFault {
    static let invalidPacket = AgentRuntimeError(code: "protocol_error", message: "Invalid embedded harness packet.")
    static let invalidSession = AgentRuntimeError(code: "resume_failed", message: "Cannot identify the saved session transcript.")
    static let tooLarge = AgentRuntimeError(code: "protocol_limit", message: "The embedded harness packet exceeds its limit.")
    static let limit = 8 * 1024 * 1024
}

private struct EmbeddedTranscript {
    let guestPath: String
    let file: URL

    init(_ guest: EmbeddedGuest, session: String) throws {
        guard session.utf8.count == 36, UUID(uuidString: session) != nil else { throw EmbeddedFault.invalidSession }
        let base = guest.config + "/projects"
        let root = guest.root.appendingPathComponent(base)
        let fs = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        guard (try root.resourceValues(forKeys: keys)).isSymbolicLink != true else { throw EmbeddedFault.invalidSession }
        var matches: [URL] = []
        for folder in try fs.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys)) {
            let info = try folder.resourceValues(forKeys: keys)
            guard info.isDirectory == true, info.isSymbolicLink != true else { continue }
            let candidate = folder.appendingPathComponent(session + ".jsonl")
            if (try? fs.attributesOfItem(atPath: candidate.path)[.type] as? FileAttributeType) == .typeRegular {
                matches.append(candidate)
            }
        }
        guard matches.count == 1 else { throw EmbeddedFault.invalidSession }
        file = matches[0]
        guestPath = base + "/" + file.deletingLastPathComponent().lastPathComponent + "/" + file.lastPathComponent
    }

    func contains(_ uuid: String) throws -> Bool {
        struct Record: Decodable { let uuid: String }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        let count = min(size, 2 * 1024 * 1024)
        try handle.seek(toOffset: size - count)
        guard let tail = try handle.read(upToCount: Int(count)) else { return false }
        let decoder = JSONDecoder()
        return tail.split(separator: 10).reversed().contains { line in
            (try? decoder.decode(Record.self, from: line).uuid) == uuid
        }
    }
}

// Lifecycle changes are confined to EmbeddedTransport. The writer queue owns all
// stdin writes and closes, so a blocked pipe never prevents an interrupt or stop.
private final class EmbeddedRun {
    let id: String
    let output: EmbeddedOutput
    let fixture: EmbeddedFixture?
    private(set) var guest: EmbeddedGuest?
    private let input = Pipe()
    private let writer = DispatchQueue(label: "ClaudeKit.GuestWriter")
    private var pid: Int32 = 0

    init(id: String, stream: AsyncThrowingStream<JSONValue, Error>.Continuation, options: JSONValue) {
        self.id = id
        output = EmbeddedOutput(id: id, stream: stream, logout: options["command"]?.stringValue == "logout")
        fixture = options["mode"]?.stringValue == "fixture" ? EmbeddedFixture() : nil
    }

    func send(_ message: JSONValue) async throws {
        let handle = input.fileHandleForWriting
        try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, Error>) in
            writer.async {
                do {
                    var data = try JSONEncoder().encode(message)
                    guard data.count <= EmbeddedFault.limit else { throw EmbeddedFault.tooLarge }
                    data.append(10)
                    try handle.write(contentsOf: data)
                    waiter.resume()
                } catch { waiter.resume(throwing: error) }
            }
        }
    }

    func close() -> Task<Void, Never>? {
        output.cancel()
        fixture?.stop()
        let handle = input.fileHandleForWriting
        writer.async { try? handle.close() }
        guard pid > 0 else { return nil }
        let child = pid
        pid = 0
        // The exit callback runs after reaping. Bound shutdown even if the
        // interpreter cannot immediately interrupt a blocking guest syscall.
        return Task { [output] in
            await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
                DispatchQueue.global().async {
                    if ck_ish_stop(child) == 0 { _ = output.done.wait(timeout: .now() + 3) }
                    waiter.resume()
                }
            }
        }
    }

    private func arguments(_ options: JSONValue, _ guest: EmbeddedGuest) throws -> [String] {
        if output.logout { return ["/bin/claude", "auth", "logout"] }
        let search = options["webSearch"]?.boolValue == true
        var args = ["/bin/claude"]
        if options["mode"]?.stringValue != "account" { args.append("--bare") }
        args += ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                 "--include-partial-messages", "--replay-user-messages", "--permission-prompt-tool", "stdio",
                 "--permission-mode", "default", "--tools", search ? "WebSearch" : "", "--strict-mcp-config",
                 "--mcp-config", #"{"mcpServers":{"ios":{"type":"sdk","name":"ios"}}}"#, "--setting-sources", "",
                 "--model", options["model"]?.stringValue ?? "claude-sonnet-4-6",
                 "--system-prompt", options["instructions"]?.stringValue ?? "Be helpful and concise."]
        if search { args += ["--settings", #"{"permissions":{"ask":["WebSearch"]}}"#] }
        if let schema = options["outputSchema"] {
            args += ["--json-schema", String(decoding: try JSONEncoder().encode(schema), as: UTF8.self)]
        }
        if options["ephemeral"]?.boolValue == true { args.append("--no-session-persistence") }
        else if let resume = options["resume"]?.stringValue {
            args += ["--resume", try EmbeddedTranscript(guest, session: resume).guestPath]
        }
        return args
    }

    func launch(guest: EmbeddedGuest, options: JSONValue, port: UInt16?) throws {
        self.guest = guest
        var env = ["HOME=/root", "PATH=/bin:/usr/bin", "TERM=dumb", "NO_COLOR=1", "SHELL=/bin/sh",
                   "TMPDIR=/tmp", "DISABLE_AUTOUPDATER=1", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1",
                   "DISABLE_TELEMETRY=1", "DISABLE_ERROR_REPORTING=1", "USE_BUILTIN_RIPGREP=0",
                   "CLAUDE_CONFIG_DIR=" + guest.config, "XDG_CONFIG_HOME=" + guest.config,
                   "XDG_DATA_HOME=" + guest.config, "XDG_STATE_HOME=" + guest.config, "XDG_CACHE_HOME=" + guest.cache]
        switch options["mode"]?.stringValue {
        case "account": break
        case "fixture":
            guard let port, port != 0 else { throw EmbeddedFault.invalidPacket }
            env += ["ANTHROPIC_BASE_URL=http://127.0.0.1:\(port)", "ANTHROPIC_API_KEY=local-fixture"]
        case "apiKey":
            guard let key = options["apiKey"]?.stringValue, !key.isEmpty else { throw EmbeddedFault.invalidPacket }
            env.append("ANTHROPIC_API_KEY=" + key)
        default: throw EmbeddedFault.invalidPacket
        }
        let args = try arguments(options, guest)
        guard !args.contains(where: { $0.utf8.contains(0) }), !env.contains(where: { $0.utf8.contains(0) }) else {
            throw EmbeddedFault.invalidPacket
        }
        let environment = env.joined(separator: "\0") + "\0"
        let stdout = Pipe(), stderr = Pipe()
        let handles = [input.fileHandleForReading, stdout.fileHandleForWriting, stderr.fileHandleForWriting]
        var argv = args.map { strdup($0) }
        defer { argv.forEach { free($0) }; handles.forEach { try? $0.close() } }
        signal(SIGPIPE, SIG_IGN)
        let retained = Unmanaged.passRetained(output)
        pid = ck_ish_launch(guest.root.path, guest.workspace, Int32(args.count), &argv, environment,
                            handles[0].fileDescriptor, handles[1].fileDescriptor, handles[2].fileDescriptor,
                            { _, status, context in
            guard let context else { return }
            let sink = Unmanaged<EmbeddedOutput>.fromOpaque(context).takeRetainedValue()
            sink.done.signal()
            if sink.logout { DispatchQueue.global().async { sink.exited(status) } }
        }, retained.toOpaque())
        guard pid > 0 else {
            retained.release()
            throw AgentRuntimeError(code: "harness_startup", message: "Embedded Claude Code launch failed (\(pid)).")
        }
        if !output.logout {
            output.emit(.object(["type": .string("host_runtime"), "platform": .string("ios"), "jitless": .bool(true),
                                 "pid": .number(Double(ProcessInfo.processInfo.processIdentifier)),
                                 "guestPID": .number(Double(pid)), "harnessVersion": .string(guest.version),
                                 "harnessSHA256": .string(guest.digest)]))
        }
        let reader = stdout.fileHandleForReading, errors = stderr.fileHandleForReading
        DispatchQueue.global().async { [output] in output.read(reader) }
        DispatchQueue.global().async { while !errors.availableData.isEmpty {} }
    }
}

/// One immutable generation per pipe. Retired readers cannot post to the next open.
private final class EmbeddedOutput: @unchecked Sendable {
    let logout: Bool
    let done = DispatchSemaphore(value: 0)
    let initialization = AsyncStream<Void>.makeStream()
    private let stream: AsyncThrowingStream<JSONValue, Error>.Continuation
    private let id: String
    private let lock = NSLock()
    private var cancelled = false

    init(id: String, stream: AsyncThrowingStream<JSONValue, Error>.Continuation, logout: Bool) {
        self.id = id
        self.stream = stream
        self.logout = logout
    }

    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
        initialization.continuation.finish()
    }

    func emit(_ event: JSONValue) {
        lock.lock(); defer { lock.unlock() }
        guard !cancelled else { return }
        switch event["type"]?.stringValue {
        case "control_response", "host_logged_out", "host_error": initialization.continuation.finish()
        default: break
        }
        if case .dropped = stream.yield(.object(["generation": .string(id), "event": event])) {
            cancelled = true
            initialization.continuation.finish()
            stream.finish(throwing: EmbeddedFault.tooLarge)
        }
    }

    func exited(_ status: Int32) {
        if status == 0 { emit(.object(["type": .string("host_logged_out")])) }
        else { fail("Claude Code logout failed (\(status)).") }
    }

    private func fail(_ message: String) {
        emit(.object(["type": .string("host_error"), "message": .string(message)]))
    }

    func read(_ handle: FileHandle) {
        var buffer = Data()
        let decoder = JSONDecoder()
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty {
                if !logout { fail("Embedded Claude Code exited.") }
                return
            }
            if logout { continue }
            buffer.append(chunk)
            while let end = buffer.firstIndex(of: 10) {
                let line = buffer[..<end]
                guard line.count <= EmbeddedFault.limit else { fail("Harness output exceeded the packet limit."); return }
                if let event = try? decoder.decode(JSONValue.self, from: line) { emit(event) }
                buffer.removeSubrange(...end)
            }
            if buffer.count > EmbeddedFault.limit { fail("Harness output exceeded the packet limit."); return }
        }
    }
}
#endif

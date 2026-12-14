import Foundation
import ClaudeKitCore
#if os(macOS)
import ClaudeKitMacRuntime
#endif

final class RawHarnessTransport: @unchecked Sendable {
    let input = Pipe(), output = Pipe()
    private let writer = DispatchQueue(label: "ClaudeKit.writer")
    private var continuation: AsyncThrowingStream<JSONValue, Error>.Continuation?
    #if os(macOS)
    private var process: Process?
    #endif
    #if os(macOS)
    private static let executable: Result<URL, Error> = Result {
        guard let assets = MacRuntime.assets else { throw HarnessAssets.missing }
        let pin = try HarnessAssets.load(assets)
        let executable = URL.cachesDirectory.appendingPathComponent("ClaudeKit/" + pin.version + "/claude")
        _ = try pin.install(from: assets, to: executable, platform: "darwin-arm64")
        return executable
    }
    #endif

    func start(nodeExecutable: URL?) throws -> AsyncThrowingStream<JSONValue, Error> {
        guard let root = Bundle.module.url(forResource: "Runtime", withExtension: nil),
              FileManager.default.fileExists(atPath: root.appendingPathComponent("vendor/harness-pin.json").path) else {
            throw AgentRuntimeError(code: "runtime_assets_missing", message: "Run Scripts/bootstrap-library.sh before building the app.")
        }
        let bootstrap = root.appendingPathComponent("host.cjs")
        let events = AsyncThrowingStream<JSONValue, Error>(bufferingPolicy: .bufferingOldest(512)) { continuation = $0 }
        let args = ["--jitless", "--no-short-builtin-calls", "--regexp-interpret-all", "--stack-size=864", bootstrap.path]
        #if os(macOS)
        guard let nodeExecutable else { throw AgentRuntimeError(code: "node_path_required", message: "Supply a local Node executable for the macOS development host.") }
        let child = Process(); child.executableURL = nodeExecutable; child.arguments = args
        var env = ProcessInfo.processInfo.environment
        if env["CLAUDEKIT_NATIVE_CLI"] == nil { env["CLAUDEKIT_NATIVE_CLI"] = try Self.executable.get().path }
        child.environment = env
        child.standardInput = input; child.standardOutput = output; child.standardError = FileHandle.nullDevice
        child.terminationHandler = { [weak self] _ in self?.continuation?.finish(throwing: AgentRuntimeError(code: "host_stopped", message: "The local harness host stopped.")) }
        try child.run(); process = child
        #else
        throw AgentRuntimeError(code: "unsupported_platform", message: "Bootstrap the iOS runtime before building this target.")
        #endif
        DispatchQueue(label: "ClaudeKit.reader", qos: .userInitiated).async { [self] in read() }
        return events
    }
    func write(_ value: JSONValue) async throws {
        let data = try JSONEncoder().encode(value)
        guard data.count <= 8 * 1024 * 1024 else { throw AgentRuntimeError(code: "protocol_limit", message: "Protocol packet exceeds limit.") }
        try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, Error>) in
            writer.async { [self] in
                do { try input.fileHandleForWriting.write(contentsOf: data + Data([10])); waiter.resume() }
                catch { waiter.resume(throwing: error) }
            }
        }
    }
    private func read() {
        var buffer = Data()
        while true {
            let data = output.fileHandleForReading.availableData
            if data.isEmpty { continuation?.finish(throwing: AgentRuntimeError(code: "host_disconnected", message: "Harness connection closed.")); return }
            buffer.append(data)
            while let newline = buffer.firstIndex(of: 10) {
                let line = buffer[..<newline]; buffer.removeSubrange(...newline)
                do {
                    guard line.count <= 8 * 1024 * 1024 else { throw AgentRuntimeError(code: "protocol_limit", message: "Harness event exceeds limit.") }
                    let packet = try JSONDecoder().decode(JSONValue.self, from: line)
                    if case .dropped = continuation?.yield(packet) { throw AgentRuntimeError(code: "protocol_overflow", message: "Harness event consumer fell behind.") }
                } catch { continuation?.finish(throwing: error); return }
            }
            if buffer.count > 8 * 1024 * 1024 { continuation?.finish(throwing: AgentRuntimeError(code: "protocol_limit", message: "Harness event exceeds limit.")); return }
        }
    }
    func shutdown() {
        #if os(macOS)
        try? input.fileHandleForWriting.close()
        if process?.isRunning == true { process?.terminate() }
        #endif
    }
}

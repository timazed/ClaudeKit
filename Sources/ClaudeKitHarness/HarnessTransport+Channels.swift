import Foundation
import ClaudeKitCore

/// Experimental integration point for an in-process host that speaks ClaudeKit's
/// channel protocol. Injected hosts own their lifecycle and never fall back to Node.
@_spi(Embedded) public protocol ClaudeHarnessTransport: Sendable {
    func start(nodeExecutable: URL?) throws -> AsyncThrowingStream<JSONValue, Error>
    func write(_ value: JSONValue) async throws
    func shutdown()
}

final class HarnessTransport: ClaudeHarnessTransport, @unchecked Sendable {
    #if os(iOS) && canImport(CKIsh)
    private let raw = EmbeddedTransport()
    #else
    private let raw = RawHarnessTransport()
    #endif

    func start(nodeExecutable: URL?) throws -> AsyncThrowingStream<JSONValue, Error> { try raw.start(nodeExecutable: nodeExecutable) }
    func write(_ value: JSONValue) async throws { try await raw.write(value) }
    func shutdown() { raw.shutdown() }
}

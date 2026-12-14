import Foundation
import XCTest
import ClaudeKitCore
@_spi(Embedded) import ClaudeKitHarness

final class EmbeddedTransportTests: XCTestCase {
    private struct Unavailable: ClaudeHarnessTransport {
        enum Failure: Error { case offline }
        func start(nodeExecutable: URL?) throws -> AsyncThrowingStream<JSONValue, Error> { throw Failure.offline }
        func write(_ value: JSONValue) async throws { XCTFail("No channel should open") }
        func shutdown() {}
    }

    func testInjectedTransportCannotFallBackToDefaultHarness() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = ClaudeCodeDriver.Configuration(authentication: .fixture, storageDirectory: directory)
        let driver = try ClaudeCodeDriver(configuration: configuration, transport: Unavailable(),
                                          capabilities: .init(sessionSwitching: false, ephemeralRequests: true))
        XCTAssertNil(try driver.makeSessionDriver())
        XCTAssertFalse(driver.capabilities.sessionSwitching)
        XCTAssertNotNil(try ClaudeCodeDriver(configuration: configuration).makeSessionDriver())
        do {
            _ = try await driver.open(.init(sessionID: nil, model: "test", instructions: "", tools: [],
                ephemeral: true, approve: { _, _ in false },
                execute: { name, _ in .init(invocationID: "", toolName: name, success: false) }))
            XCTFail("Expected the injected transport's failure")
        } catch Unavailable.Failure.offline {}
    }
}

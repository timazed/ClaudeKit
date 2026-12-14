import Foundation
import Combine
import ClaudeKit
@_spi(Embedded) import ClaudeKitHarness

@MainActor
final class GuestSession: ObservableObject, ClaudeSignInPresenting {
    @Published var status = "Preparing"
    @Published var output = ""
    @Published var loginURL: URL?
    @Published var ready = false
    private var fixture: Fixture?
    private var driver: ClaudeCodeDriver?
    private var versionOnly = false
    private let checkLogin = ProcessInfo.processInfo.arguments.contains("--check-login")
    private var chunks = 0
    private var toolCalls = 0
    private var checked = false

    func start(root: URL, versionOnly: Bool) {
        self.versionOnly = versionOnly
        status = "Starting Claude Code"
        Task { [self] in
            do {
                var port: UInt16?
                if !versionOnly && !checkLogin && ProcessInfo.processInfo.arguments.contains("--fixture") {
                    let server = Fixture()
                    fixture = server
                    port = await withCheckedContinuation { continuation in
                        server.start { continuation.resume(returning: $0) }
                    }
                    guard port != 0 else { throw GuestTransport.Fault.protocolError }
                }
                record("starting")
                let transport = GuestTransport(root: root, port: port, versionOnly: versionOnly, checkLogin: checkLogin)
                if versionOnly {
                    let events = try transport.start(nodeExecutable: nil)
                    try await transport.write(.object(["generation": .string("version"), "op": .string("open"),
                        "options": .object(["mode": .string("account"), "ephemeral": .bool(true)])]))
                    for try await packet in events where packet["event"]?.stringValue == GuestTransport.version {
                        status = "Version verified"
                        output = GuestTransport.version + " (Claude Code)"
                        record("version", passed: true)
                        return
                    }
                    throw GuestTransport.Fault.stopped
                }
                let configuration = ClaudeCodeDriver.Configuration(authentication: port == nil ? .claudeAccount : .fixture)
                let driver = try ClaudeCodeDriver(configuration: configuration, transport: transport,
                    capabilities: HarnessCapabilities(sessionSwitching: false, ephemeralRequests: true))
                self.driver = driver
                let tools: [ToolDefinition] = fixture == nil ? [] : [
                    .init(name: "read_proof", description: "Read the test value from this iPhone.",
                          inputSchema: .object(["type": .string("object"), "properties": .object([:])]),
                          approvalPolicy: .requiresApproval)
                ]
                let account = try await driver.open(.init(sessionID: nil, model: "claude-sonnet-4-6",
                    instructions: "Answer concisely.", tools: tools, ephemeral: true,
                    approve: { name, _ in !tools.isEmpty && name == "read_proof" },
                    execute: { [weak self] name, _ in
                        guard let value = await self?.readProof(name) else {
                            return .init(invocationID: "", toolName: name, success: false)
                        }
                        return .init(invocationID: "proof", toolName: name, success: true, content: [.text(value)])
                    }))
                ready = true
                status = account == nil ? "Send /login to sign in" : "Ready"
                record("initialized")
                if checkLogin { send("/login") }
                else if fixture != nil { send("STANDALONE_TEST") }
            } catch { failed(error) }
        }
    }

    private func readProof(_ name: String) -> String? {
        guard let fixture, name == "read_proof", toolCalls == 0 else { return nil }
        toolCalls += 1
        return fixture.proof
    }

    func present(_ request: ClaudeSignInRequest) async {
        if checkLogin {
            let items = URLComponents(url: request.automaticURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
            checked = items.contains { $0.name == "code_challenge_method" && $0.value == "S256" }
                && items.contains { $0.name == "code_challenge" && !($0.value ?? "").isEmpty }
            status = checked ? "Sign-in URL verified" : "Missing PKCE challenge"
            record(checked ? "login" : "failed", passed: checked)
            await driver?.close()
        } else {
            loginURL = request.automaticURL
            status = "Finish sign-in in your browser"
        }
    }

    func dismiss() async { loginURL = nil }

    func send(_ text: String) {
        guard ready, let driver, !text.isEmpty else { return }
        ready = false
        output = ""
        chunks = 0
        Task { [self] in
            do {
                if text == "/login" && fixture == nil {
                    status = "Requesting sign-in"
                    _ = try await driver.signIn(presenter: self)
                    status = "Signed in"
                } else {
                    status = "Waiting for Claude Code"
                    let result = try await driver.run(text) { [weak self] event in
                        if case .text(let chunk) = event { await self?.append(chunk) }
                    }
                    if let fixture {
                        let ok = output == fixture.proof && result.text == fixture.proof && chunks > 0 && toolCalls == 1
                        status = ok ? "Local round trip passed" : "Unexpected fixture result"
                        record(ok ? "passed" : "failed", passed: ok)
                    } else { status = "Ready" }
                    output = result.text
                }
                ready = fixture == nil
            } catch {
                if checked { return }
                if text == "/login" {
                    status = "Try /login again"
                    ready = true
                    record("login-failed")
                } else { failed(error) }
            }
        }
    }

    private func append(_ text: String) {
        output += text
        chunks += 1
    }

    private func failed(_ error: Error) {
        status = "Claude Code could not complete the request"
        output = (error as? AgentRuntimeError)?.code ?? "Restart Linux Lab to retry."
        record("failed")
    }

    private func record(_ stage: String, passed: Bool = false) {
        guard fixture != nil || versionOnly || checkLogin else { return }
        let report: [String: Any] = ["stage": stage, "pid": ProcessInfo.processInfo.processIdentifier,
            "version": GuestTransport.version, "sha256": GuestTransport.digest, "verified": passed,
            "fixture": fixture != nil, "driver": driver != nil, "textEvents": chunks, "toolCalls": toolCalls]
        let file = URL.documentsDirectory.appendingPathComponent("proof.json")
        try? JSONSerialization.data(withJSONObject: report).write(to: file, options: .atomic)
    }
}

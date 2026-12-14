#if canImport(Network)
import Foundation
import Network

/// Local Messages API for the official embedded CLI. Only the app executes tools.
/// All mutable listener and request state is confined to the serial queue.
final class EmbeddedFixture: @unchecked Sendable {
    private let queue = DispatchQueue(label: "ClaudeKit.EmbeddedFixture")
    private var listener: NWListener?
    private var pending: CheckedContinuation<UInt16, Error>?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var requests = 0
    private let note = "Official harness on iOS: " + UUID().uuidString
    private typealias Object = [String: Any]

    deinit {
        listener?.cancel()
        pending?.resume(throwing: CancellationError())
        connections.values.forEach { $0.cancel() }
    }

    func start() async throws -> UInt16 {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    guard self.listener == nil else {
                        continuation.resume(throwing: NWError.posix(.EALREADY))
                        return
                    }
                    let parameters = NWParameters.tcp
                    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
                    do {
                        let server = try NWListener(using: parameters)
                        self.pending = continuation
                        self.listener = server
                        server.stateUpdateHandler = { [weak self, weak server] state in
                            guard let self, let server, self.listener === server else { return }
                            switch state {
                            case .ready:
                                if let port = server.port {
                                    self.pending?.resume(returning: port.rawValue)
                                    self.pending = nil
                                } else { self.close(NWError.posix(.EADDRNOTAVAIL)) }
                            case .failed(let error): self.close(error)
                            case .cancelled: self.close(CancellationError())
                            default: break
                            }
                        }
                        server.newConnectionHandler = { [weak self, weak server] connection in
                            guard let self, let server, self.listener === server else { connection.cancel(); return }
                            self.accept(connection)
                        }
                        server.start(queue: self.queue)
                    } catch { continuation.resume(throwing: error) }
                }
            }
        } onCancel: { stop() }
    }

    func stop() { queue.async { self.close(CancellationError()) } }

    private func close(_ error: Error) {
        listener?.cancel()
        listener = nil
        pending?.resume(throwing: error)
        pending = nil
        connections.values.forEach { $0.cancel() }
        connections.removeAll()
    }

    private func accept(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.connections[id] = nil
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 30) { [weak connection] in connection?.cancel() }
        read(connection, Data())
    }

    private func read(_ connection: NWConnection, _ partial: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self, error == nil, let data else { connection.cancel(); return }
            var request = partial
            request.append(data)
            let limit = 8 * 1024 * 1024
            guard request.count <= limit + 65536 else { connection.cancel(); return }
            if let delimiter = request.range(of: Data("\r\n\r\n".utf8)) {
                let lines = String(decoding: request[..<delimiter.lowerBound], as: UTF8.self)
                    .components(separatedBy: "\r\n")
                let fields = lines[0].split(separator: " ")
                let lengths = lines.filter { $0.lowercased().hasPrefix("content-length:") }
                guard fields.count == 3, fields[0] == "POST", lengths.count == 1,
                      let length = Int(lengths[0].dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)),
                      (0...limit).contains(length) else {
                    self.respond(connection, "{}", status: "400 Bad Request")
                    return
                }
                if request.count >= delimiter.upperBound + length {
                    let path = String(fields[1].prefix { $0 != "?" })
                    let payload = request.subdata(in: delimiter.upperBound..<(delimiter.upperBound + length))
                    self.handle(connection, path, payload)
                    return
                }
            } else if request.count > 65536 { connection.cancel(); return }
            if done { connection.cancel() } else { self.read(connection, request) }
        }
    }

    private func handle(_ connection: NWConnection, _ path: String, _ payload: Data) {
        if path == "/v1/messages/count_tokens" {
            respond(connection, #"{"input_tokens":100}"#)
            return
        }
        guard path == "/v1/messages" else {
            respond(connection, #"{"error":"Not a fixture endpoint"}"#, status: "404 Not Found")
            return
        }
        do {
            guard let body = try JSONSerialization.jsonObject(with: payload) as? Object else {
                throw Failure("Invalid Messages request")
            }
            requests += 1
            let block = try reply(to: body)
            let tool = block["type"] as? String == "tool_use"
            let reason = tool ? "tool_use" : "end_turn"
            let id = "msg_fixture_\(requests)"
            var message: Object = [
                "id": id, "type": "message", "role": "assistant",
                "model": body["model"] as? String ?? "claude-sonnet-4-6", "content": [],
                "stop_reason": NSNull(), "stop_sequence": NSNull(),
                "usage": ["input_tokens": 100, "output_tokens": 0]
            ]
            if body["stream"] as? Bool == false {
                message["content"] = [block]
                message["stop_reason"] = reason
                message["usage"] = ["input_tokens": 100, "output_tokens": 30]
                respond(connection, json(message))
                return
            }
            var events = ""
            func emit(_ type: String, _ fields: Object = [:]) {
                var event = fields
                event["type"] = type
                events += "event: \(type)\ndata: \(json(event))\n\n"
            }
            emit("message_start", ["message": message])
            var start = block
            let value: String
            if tool {
                start["input"] = Object()
                value = json(block["input"] as? Object ?? [:])
            } else {
                start["text"] = ""
                value = block["text"] as? String ?? ""
            }
            emit("content_block_start", ["index": 0, "content_block": start])
            var remaining = value[...]
            while !remaining.isEmpty {
                let chunk = String(remaining.prefix(12))
                remaining = remaining.dropFirst(12)
                let delta = tool ? ["type": "input_json_delta", "partial_json": chunk] : ["type": "text_delta", "text": chunk]
                emit("content_block_delta", ["index": 0, "delta": delta])
            }
            emit("content_block_stop", ["index": 0])
            emit("message_delta", ["delta": ["stop_reason": reason, "stop_sequence": NSNull()] as Object,
                                   "usage": ["output_tokens": 30]])
            emit("message_stop")
            respond(connection, events, type: "text/event-stream", id: id)
        } catch {
            let message = (error as? Failure)?.reason ?? "Invalid fixture request"
            let body: Object = ["type": "error", "error": ["type": "invalid_request_error", "message": message]]
            respond(connection, json(body), status: "400 Bad Request")
        }
    }

    private func json(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    private func respond(_ connection: NWConnection, _ body: String,
                         status: String = "200 OK", type: String = "application/json", id: String? = nil) {
        var headers = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.utf8.count)\r\n"
        if let id { headers += "Cache-Control: no-cache\r\nRequest-Id: \(id)\r\n" }
        let response = headers + "Connection: close\r\n\r\n" + body
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }
}

private extension EmbeddedFixture {
    struct Failure: Error {
        let reason: String
        init(_ reason: String) { self.reason = reason }
    }

    private func reply(to body: Object) throws -> Object {
        let messages = body["messages"] as? [Object] ?? []
        let request = json(messages)
        let gallery = request.contains("Save my Saturday plan:")
        let expected = gallery ? "Saturday in Sydney\n• Coffee in Surry Hills\n• Walk through the Royal Botanic Garden\n• Lunch by the harbour" : note
        let blocks = messages.flatMap { $0["content"] as? [Object] ?? [] }
        let results = blocks.filter { $0["type"] as? String == "tool_result" }
        let tools = (body["tools"] as? [Object] ?? []).compactMap { $0["name"] as? String }
        let resume = messages.contains { ($0["content"] as? String)?.contains("RESUME_PROOF") == true }
            || blocks.contains { $0["type"] as? String == "text" && ($0["text"] as? String)?.contains("RESUME_PROOF") == true }
        func use(_ name: String) -> Object? {
            blocks.first { $0["type"] as? String == "tool_use" && $0["name"] as? String == name }
        }
        func result(_ id: String) -> Object? { results.first { $0["tool_use_id"] as? String == id } }
        func content(_ result: Object) -> String {
            if let text = result["content"] as? String { return text }
            let items = result["content"] as? [Object] ?? []
            return items.compactMap { $0["text"] as? String }.joined(separator: "\n")
        }
        func text(_ value: String) -> Object { ["type": "text", "text": value] }
        func tool(_ name: String, _ id: String, _ input: Object = [:]) -> Object {
            ["type": "tool_use", "name": name, "id": id, "input": input]
        }
        func image(_ block: Object, png: Bool) -> Bool {
            guard block["type"] as? String == "image", let source = block["source"] as? Object,
                  source["type"] as? String == "base64" else { return false }
            return !png || source["media_type"] as? String == "image/png"
        }

        if gallery && tools.contains("StructuredOutput") {
            if use("StructuredOutput") != nil { return text("Your weekend itinerary is ready in the requested format.") }
            return tool("StructuredOutput", "toolu_gallery_json",
                        ["answer": "09:00 — Coffee in Surry Hills. 10:30 — Royal Botanic Garden walk. 12:30 — Lunch by Sydney Harbour."])
        }
        if request.contains("IMAGE_TOOL_PROOF") {
            if results.isEmpty { return tool("mcp__ios__read_image", "toolu_image") }
            guard results.contains(where: { item in
                item["is_error"] as? Bool != true && (item["content"] as? [Object] ?? []).contains { image($0, png: false) }
            }) else { throw Failure("Missing native tool image") }
            return text("IMAGE_TOOL_OK")
        }
        if request.contains("IMAGE_PROOF") {
            guard blocks.contains(where: { image($0, png: true) }) else { throw Failure("Missing image input") }
            return text("IMAGE_OK")
        }
        if request.contains("JSON_PROOF") {
            guard tools.contains("StructuredOutput") else { throw Failure("Missing structured output tool") }
            if use("StructuredOutput") != nil { return text("JSON complete") }
            return tool("StructuredOutput", "toolu_json", ["answer": "verified"])
        }
        let write = "mcp__ios__write_note"
        let read = "mcp__ios__read_note"
        if resume {
            guard let input = use(write)?["input"] as? Object, let original = input["text"] as? String,
                  !original.isEmpty, let id = use(read)?["id"] as? String, let readback = result(id),
                  readback["is_error"] as? Bool != true, content(readback).contains(original) else {
                throw Failure("Resumed model context does not contain the original write and successful read result")
            }
            return text("RESUME_OK: " + original)
        }
        if results.isEmpty {
            guard tools.contains(write), tools.contains(read) else { throw Failure("Native MCP tools missing from model request") }
            return tool(write, "toolu_fixture_write", ["text": expected])
        }
        guard !results.contains(where: { $0["is_error"] as? Bool == true }) else { throw Failure("Harness returned a tool error") }
        guard let readback = result("toolu_fixture_read") else {
            guard let written = result("toolu_fixture_write"), content(written).contains("saved") else {
                throw Failure("Native write acknowledgement missing")
            }
            return tool(read, "toolu_fixture_read")
        }
        guard content(readback).contains(expected) else { throw Failure("Read-back content does not match the unique test nonce") }
        if request.contains("RECORDS_PROOF") { return text("{\"answer\":\"one\"}\n{\"answer\":\"two\"}\n") }
        if request.contains("XML_PROOF") { return text("<answer>verified</answer>") }
        if gallery { return text("Your Saturday plan is saved.\n\n\(expected)\n\nI read the note back and checked that every stop is there.") }
        return text("PROOF_OK: " + expected)
    }
}
#endif

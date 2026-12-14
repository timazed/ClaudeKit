import Foundation
import Network

/// A loopback Messages endpoint for testing the guest CLI without a real account.
final class Fixture {
    let proof = "CK_OK_" + UUID().uuidString
    private let queue = DispatchQueue(label: "LinuxLab.Fixture")
    private var listener: NWListener?
    private typealias Object = [String: Any]

    deinit { listener?.cancel() }

    func start(completion: @escaping (UInt16) -> Void) {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        do {
            let listener = try NWListener(using: parameters)
            self.listener = listener
            listener.stateUpdateHandler = { [weak listener] state in
                let port: UInt16
                switch state {
                case .ready: port = listener?.port?.rawValue ?? 0
                case .failed: port = 0
                default: return
                }
                listener?.stateUpdateHandler = nil
                DispatchQueue.main.async { completion(port) }
            }
            listener.newConnectionHandler = { [weak self] connection in
                guard let self else { connection.cancel(); return }
                connection.start(queue: self.queue)
                self.read(connection, Data())
            }
            listener.start(queue: queue)
        } catch {
            DispatchQueue.main.async { completion(0) }
        }
    }

    private func read(_ connection: NWConnection, _ partial: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self, error == nil, let data else { connection.cancel(); return }
            var request = partial
            request.append(data)
            guard request.count <= 8 * 1024 * 1024 else { connection.cancel(); return }
            if let delimiter = request.range(of: Data("\r\n\r\n".utf8)) {
                let lines = String(decoding: request[..<delimiter.lowerBound], as: UTF8.self)
                    .components(separatedBy: "\r\n")
                let fields = lines[0].split(separator: " ")
                let lengths = lines.filter { $0.lowercased().hasPrefix("content-length:") }
                guard fields.count == 3, fields[0] == "POST", lengths.count == 1,
                      let length = Int(lengths[0].dropFirst(15).trimmingCharacters(in: .whitespaces)),
                      (0...8 * 1024 * 1024).contains(length) else {
                    self.respond(connection, "{}", status: "400 Bad Request")
                    return
                }
                if request.count >= delimiter.upperBound + length {
                    let path = String(fields[1].prefix { $0 != "?" })
                    let payload = request.subdata(in: delimiter.upperBound..<(delimiter.upperBound + length))
                    self.handle(connection, path, payload)
                    return
                }
            }
            if done { connection.cancel() } else { self.read(connection, request) }
        }
    }

    private func handle(_ connection: NWConnection, _ path: String, _ payload: Data) {
        if path == "/v1/messages/count_tokens" {
            respond(connection, #"{"input_tokens":100}"#)
            return
        }
        guard path == "/v1/messages",
              let body = try? JSONSerialization.jsonObject(with: payload) as? Object,
              let messages = body["messages"] as? [Object],
              messages.contains(where: Self.isTestPrompt) else {
            respond(connection, #"{"type":"error","error":{"type":"invalid_request_error","message":"Expected STANDALONE_TEST"}}"#,
                    status: "400 Bad Request")
            return
        }
        let blocks = messages.flatMap { $0["content"] as? [Object] ?? [] }
        let hasResult = blocks.contains {
            $0["type"] as? String == "tool_result" && $0["tool_use_id"] as? String == "toolu_proof"
                && json($0).contains(proof)
        }
        if !hasResult && blocks.contains(where: { $0["type"] as? String == "tool_result" }) {
            respond(connection, #"{"error":"Wrong tool result"}"#, status: "400 Bad Request")
            return
        }
        let tool: Object = ["type": "tool_use", "name": "mcp__ios__read_proof", "id": "toolu_proof", "input": Object()]
        let reason = hasResult ? "end_turn" : "tool_use"
        var message: Object = [
            "id": "msg_" + UUID().uuidString, "type": "message", "role": "assistant",
            "model": body["model"] as? String ?? "claude-sonnet-4-6", "content": [],
            "stop_reason": NSNull(), "stop_sequence": NSNull(),
            "usage": ["input_tokens": 100, "output_tokens": 0]
        ]
        if body["stream"] as? Bool != true {
            message["content"] = hasResult ? [["type": "text", "text": proof] as Object] : [tool]
            message["stop_reason"] = reason
            message["usage"] = ["input_tokens": 100, "output_tokens": 20]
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
        if hasResult {
            emit("content_block_start", ["index": 0, "content_block": ["type": "text", "text": ""]])
            emit("content_block_delta", ["index": 0, "delta": ["type": "text_delta", "text": proof]])
        } else {
            emit("content_block_start", ["index": 0, "content_block": tool])
            emit("content_block_delta", ["index": 0, "delta": ["type": "input_json_delta", "partial_json": "{}"]])
        }
        emit("content_block_stop", ["index": 0])
        emit("message_delta", ["delta": ["stop_reason": reason, "stop_sequence": NSNull()] as Object,
                               "usage": ["output_tokens": 20]])
        emit("message_stop")
        respond(connection, events, type: "text/event-stream")
    }

    private static func isTestPrompt(_ message: Object) -> Bool {
        guard message["role"] as? String == "user" else { return false }
        if let text = message["content"] as? String { return text.contains("STANDALONE_TEST") }
        return (message["content"] as? [Object])?.contains {
            $0["type"] as? String == "text" && ($0["text"] as? String)?.contains("STANDALONE_TEST") == true
        } ?? false
    }

    private func json(_ object: Object) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    private func respond(_ connection: NWConnection, _ body: String,
                         status: String = "200 OK", type: String = "application/json") {
        let response = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n" + body
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }
}

import Foundation

struct ApprovalRequest: Equatable {
    var runID: String
    var requestID: String?
    var summary: String
}

enum LLMEvent {
    case text(String)
    case reasoning
    case tool(label: String?, emoji: String)
    case approval(ApprovalRequest)
}

struct ServiceError: LocalizedError {
    let message: String
    var errorDescription: String? { message }

    static func check(_ response: URLResponse, body: Data = Data()) throws {
        guard let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) else { return }
        let detail = String(decoding: body.prefix(300), as: UTF8.self)
        throw ServiceError(message: "HTTP \(http.statusCode) \(detail)")
    }
}

/// Chat client for the Hermes API server and other OpenAI-compatible endpoints.
struct LLMClient {
    var kind: LLMKind
    var baseURL: String
    var apiKey: String
    var provider: String
    var model: String
    var claudeModel: String
    var codexModel: String

    func url(_ path: String) throws -> URL {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if base.hasSuffix("/v1") { base.removeLast(3) }
        guard let url = URL(string: base + path), url.host() != nil else {
            throw ServiceError(message: "接口地址无效：\(baseURL)")
        }
        return url
    }

    init(prefs: Preferences, apiKey: String) {
        kind = prefs.llmKind
        baseURL = prefs.llmBaseURL
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        provider = prefs.llmProvider.trimmingCharacters(in: .whitespaces)
        model = prefs.llmModel.trimmingCharacters(in: .whitespaces)
        claudeModel = prefs.claudeModel
        codexModel = prefs.codexModel.trimmingCharacters(in: .whitespaces)
    }

    private func request(_ path: String) throws -> URLRequest {
        var request = URLRequest(url: try url(path))
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    func models() async throws -> [String] {
        var request = try request("/v1/models")
        request.timeoutInterval = 10
        let (data, response) = try await URLSession.shared.data(for: request)
        try ServiceError.check(response, body: data)
        struct List: Decodable {
            struct Item: Decodable { let id: String }
            let data: [Item]
        }
        return try JSONDecoder().decode(List.self, from: data).data.map(\.id)
    }

    func stream(messages: [ChatMessage], persona: String, sessionID: String) -> AsyncThrowingStream<LLMEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await run(messages: messages, persona: persona, sessionID: sessionID, into: continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func run(messages: [ChatMessage], persona: String, sessionID: String,
                     into continuation: AsyncThrowingStream<LLMEvent, Error>.Continuation) async throws {
        if let agent = kind.localAgent {
            return try await agent.run(prompt: Self.transcript(messages),
                                       system: persona.isEmpty ? "你是一个简洁的助手。" : persona,
                                       model: agent == .claude ? claudeModel : codexModel, into: continuation)
        }
        // Pictures go along only with the newest question; earlier ones are in the server's session.
        let recent = Array(messages.suffix(40))
        var wire: [[String: Any]] = recent.enumerated().map { offset, message in
            let pictures = (message.media ?? []).filter { $0.kind == .image }
            if message.role == .user, offset == recent.count - 1, !pictures.isEmpty {
                var content: [[String: Any]] = [["type": "text", "text": message.text.isEmpty ? "请看这张图片。" : message.text]]
                for picture in pictures {
                    if let url = Attachments.dataURL(picture) {
                        content.append(["type": "image_url", "image_url": ["url": url]])
                    }
                }
                return ["role": message.role.rawValue, "content": content]
            }
            var text = message.text.isEmpty && message.role == .user && !pictures.isEmpty ? "（发了一张图片）" : message.text
            if let note = message.note { text += "\n（\(note)）" }
            return ["role": message.role.rawValue, "content": text]
        }
        if !persona.isEmpty { wire.insert(["role": "system", "content": persona], at: 0) }
        var body: [String: Any] = ["messages": wire, "stream": true]
        if !model.isEmpty { body["model"] = model }
        // Hermes only honours `model` when the provider is named alongside it.
        if kind == .hermes, !provider.isEmpty { body["provider"] = provider }

        var request = try request("/v1/chat/completions")
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Hermes only honours session headers on authenticated requests.
        if kind == .hermes, !apiKey.isEmpty {
            request.setValue(sessionID, forHTTPHeaderField: "X-Hermes-Session-Id")
            request.setValue("noomi-desktop", forHTTPHeaderField: "X-Hermes-Session-Key")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count >= 300 { break }
            }
            try ServiceError.check(response, body: data)
        }

        // `lines` drops blank separators, so an event name applies to the next data line.
        var event = ""
        for try await line in bytes.lines {
            if line.hasPrefix("event:") {
                event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                continue
            }
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { return }
            defer { event = "" }
            guard let json = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any]
            else { continue }
            try handle(event: event, json: json, into: continuation)
        }
        try Task.checkCancellation()
    }

    /// The command keeps no session of its own, so the conversation goes along as text.
    private static func transcript(_ messages: [ChatMessage]) -> String {
        let lines = messages.suffix(20).map { message in
            var text = message.text
            if !(message.media ?? []).isEmpty, message.role == .user { text += "（附了图片，这种接入方式看不到）" }
            if let note = message.note { text += "（\(note)）" }
            return (message.role == .user ? "用户：" : "你：") + text
        }
        guard lines.count > 1, let latest = lines.last else { return messages.last?.text ?? "" }
        return "此前的对话：\n" + lines.dropLast().joined(separator: "\n") + "\n\n现在请直接回复下面这句，不要带“你：”：\n" + latest
    }

    private func handle(event: String, json: [String: Any],
                        into continuation: AsyncThrowingStream<LLMEvent, Error>.Continuation) throws {
        switch event {
        case "hermes.tool.progress":
            let running = json["status"] as? String == "running"
            let label = (json["label"] as? String) ?? (json["tool"] as? String)
            continuation.yield(.tool(label: running ? label : nil, emoji: json["emoji"] as? String ?? "🔧"))
        case "approval.request":
            guard let runID = json["run_id"] as? String else { return }
            let summary = [json["description"], json["command"]]
                .compactMap { $0 as? String }
                .joined(separator: "\n")
            continuation.yield(.approval(ApprovalRequest(
                runID: runID, requestID: json["request_id"] as? String,
                summary: summary.isEmpty ? "Hermes 请求执行一项操作" : summary)))
        case "hermes.status":
            return
        default:
            if let error = json["error"] as? [String: Any] {
                throw ServiceError(message: error["message"] as? String ?? "模型返回错误")
            }
            guard let choice = (json["choices"] as? [[String: Any]])?.first else { return }
            if let delta = choice["delta"] as? [String: Any] {
                if let text = delta["content"] as? String, !text.isEmpty {
                    continuation.yield(.text(text))
                } else if delta["reasoning_content"] is String {
                    continuation.yield(.reasoning)
                }
            }
            if choice["finish_reason"] as? String == "error" {
                throw ServiceError(message: "Hermes 本轮执行失败，请查看网关日志")
            }
        }
    }

    func respond(to approval: ApprovalRequest, allow: Bool) async throws {
        var request = try request("/v1/runs/\(approval.runID)/approval")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body = ["choice": allow ? "once" : "deny"]
        body["request_id"] = approval.requestID
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        try ServiceError.check(response, body: data)
    }
}

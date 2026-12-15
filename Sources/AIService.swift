import Foundation

struct ChatRequest {
    var model: String
    var provider: Provider
    var apiKey: String
    var system: String
    var messages: [ChatMessage]
    var maxTokens: Int
    var showThinking: Bool
    var webSearch: Bool = false
    /// "low" = answer fast with little reasoning (Groq gpt-oss, Gemini Flash-Lite). nil = model default.
    var effort: String? = nil
}

enum StreamEvent {
    case text(String)
    case thinking(String)
    case searching(String)
    case sources([SourceLink])
}

enum AIError: LocalizedError {
    case missingKey(Provider)
    case http(Int, String)
    case api(String)

    var errorDescription: String? {
        switch self {
        case .missingKey(let p):
            return trf("ยังไม่ได้ใส่ API key ของ %@ ไปที่ ตั้งค่า เพื่อใส่ key ก่อนนะครับ", p.displayName)
        case .http(let code, let message):
            switch code {
            case 401, 403: return trf("API key ไม่ถูกต้องหรือไม่มีสิทธิ์ (%@)\n%@", code, message)
            case 429: return trf("ใช้งานเกินโควตาหรือส่งถี่เกินไป ลองใหม่อีกครั้งภายหลัง (429)\n%@", message)
            case 529, 503: return trf("เซิร์ฟเวอร์ไม่ว่างชั่วคราว ลองใหม่อีกครั้ง (%@)\n%@", code, message)
            default: return trf("เกิดข้อผิดพลาด (%@)\n%@", code, message)
            }
        case .api(let message):
            return message
        }
    }
}

/// Keeps per-stream state for Anthropic SSE parsing (tool inputs arrive in pieces).
private final class AnthropicStreamParser {
    private var toolInputs: [Int: String] = [:]
    private var toolSinceText = false
    private var hasText = false

    func parse(_ json: [String: Any]) throws -> [StreamEvent] {
        let type = json["type"] as? String ?? ""
        let index = json["index"] as? Int ?? -1

        switch type {
        case "content_block_start":
            guard let block = json["content_block"] as? [String: Any] else { return [] }
            switch block["type"] as? String ?? "" {
            case "server_tool_use":
                toolSinceText = true
                if let input = block["input"] as? [String: Any],
                   let q = input["query"] as? String, !q.isEmpty {
                    return [.searching(q)]
                }
                toolInputs[index] = ""
                return []
            case "web_search_tool_result":
                toolSinceText = true
                guard let content = block["content"] as? [[String: Any]] else { return [] }
                let links: [SourceLink] = content.compactMap { item in
                    guard let url = item["url"] as? String else { return nil }
                    let title = (item["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? url
                    return SourceLink(title: title, url: url)
                }
                return links.isEmpty ? [] : [.sources(links)]
            case "text":
                if hasText && toolSinceText {
                    toolSinceText = false
                    return [.text("\n\n")]
                }
                return []
            default:
                return []
            }

        case "content_block_delta":
            guard let delta = json["delta"] as? [String: Any] else { return [] }
            switch delta["type"] as? String ?? "" {
            case "text_delta":
                if let t = delta["text"] as? String, !t.isEmpty {
                    hasText = true
                    return [.text(t)]
                }
            case "thinking_delta":
                if let t = delta["thinking"] as? String { return [.thinking(t)] }
            case "input_json_delta":
                if toolInputs[index] != nil, let part = delta["partial_json"] as? String {
                    toolInputs[index, default: ""] += part
                }
            default:
                break
            }
            return []

        case "content_block_stop":
            if let raw = toolInputs.removeValue(forKey: index),
               let data = raw.data(using: .utf8),
               let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               let q = obj["query"] as? String, !q.isEmpty {
                return [.searching(q)]
            }
            return []

        case "error":
            let err = json["error"] as? [String: Any]
            throw AIError.api(err?["message"] as? String ?? tr("เกิดข้อผิดพลาดจากเซิร์ฟเวอร์"))

        default:
            return []
        }
    }
}

enum AIService {

    // MARK: - Public

    static func stream(_ req: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard !req.apiKey.isEmpty else { throw AIError.missingKey(req.provider) }
                    let urlRequest = try makeURLRequest(req)
                    let (bytes, response) = try await URLSession.shared.bytes(for: urlRequest)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0

                    if status != 200 {
                        var body = ""
                        for try await line in bytes.lines {
                            body += line + "\n"
                            if body.count > 4000 { break }
                        }
                        throw AIError.http(status, extractErrorMessage(body))
                    }

                    let anthropicParser = AnthropicStreamParser()
                    var seenGeminiQueries = Set<String>()

                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard line.hasPrefix("data:") else { continue }
                        let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                        if payload.isEmpty || payload == "[DONE]" { continue }
                        guard let data = payload.data(using: .utf8),
                              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                        else { continue }

                        let events: [StreamEvent]
                        switch req.provider {
                        case .anthropic:
                            events = try anthropicParser.parse(json)
                        case .groq:
                            events = try parseOpenAI(json)
                        case .gemini:
                            events = try parseGemini(json).filter { event in
                                if case .searching(let q) = event {
                                    return seenGeminiQueries.insert(q).inserted
                                }
                                return true
                            }
                        }
                        for event in events {
                            continuation.yield(event)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// Checks an API key by listing models (free, no tokens used).
    static func validateKey(provider: Provider, key: String) async throws {
        var r: URLRequest
        switch provider {
        case .anthropic:
            r = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models?limit=1")!)
            r.setValue(key, forHTTPHeaderField: "x-api-key")
            r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .gemini:
            r = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1")!)
            r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        case .groq:
            r = URLRequest(url: URL(string: "https://api.groq.com/openai/v1/models")!)
            r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        r.timeoutInterval = 20
        let result: (Data, URLResponse)
        do {
            result = try await URLSession.shared.data(for: r)
        } catch {
            throw AIError.api(tr("เชื่อมต่ออินเทอร์เน็ตไม่ได้ ลองตรวจสอบสัญญาณแล้วลองใหม่"))
        }
        let (data, response) = result
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let body = String(data: data, encoding: .utf8) ?? ""
            if status == 400 || status == 401 || status == 403 {
                throw AIError.api(trf("key นี้ใช้ไม่ได้ ลองคัดลอกใหม่อีกครั้ง\n(%@)", extractErrorMessage(body)))
            }
            throw AIError.http(status, extractErrorMessage(body))
        }
    }

    /// Collects a full reply. Used for auto titles.
    static func complete(_ req: ChatRequest) async throws -> String {
        var result = ""
        for try await event in stream(req) {
            if case .text(let t) = event { result += t }
        }
        return result
    }

    // MARK: - Request building

    private static func makeURLRequest(_ req: ChatRequest) throws -> URLRequest {
        switch req.provider {
        case .anthropic:
            var r = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
            r.httpMethod = "POST"
            r.timeoutInterval = 600
            r.setValue("application/json", forHTTPHeaderField: "content-type")
            r.setValue(req.apiKey, forHTTPHeaderField: "x-api-key")
            r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

            var body: [String: Any] = [
                "model": req.model,
                "max_tokens": req.maxTokens,
                "stream": true,
                "messages": anthropicMessages(req.messages)
            ]
            let system = req.system.trimmingCharacters(in: .whitespacesAndNewlines)
            if !system.isEmpty { body["system"] = system }
            if req.showThinking {
                body["thinking"] = ["type": "adaptive", "display": "summarized"]
            }
            if req.webSearch {
                body["tools"] = [["type": "web_search_20250305", "name": "web_search", "max_uses": 5]]
            }
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
            return r

        case .groq:
            var r = URLRequest(url: URL(string: "https://api.groq.com/openai/v1/chat/completions")!)
            r.httpMethod = "POST"
            r.timeoutInterval = 600
            r.setValue("application/json", forHTTPHeaderField: "content-type")
            r.setValue("Bearer \(req.apiKey)", forHTTPHeaderField: "Authorization")

            var messages: [[String: Any]] = []
            let system = req.system.trimmingCharacters(in: .whitespacesAndNewlines)
            if !system.isEmpty { messages.append(["role": "system", "content": system]) }
            messages.append(contentsOf: openAIMessages(req.messages))

            var body: [String: Any] = [
                "model": req.model,
                "messages": messages,
                "stream": true,
                "max_completion_tokens": min(req.maxTokens, 32000)
            ]
            if let effort = req.effort, req.model.contains("gpt-oss") { body["reasoning_effort"] = effort }
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
            return r

        case .gemini:
            let model = req.model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? req.model
            let urlString = "https://generativelanguage.googleapis.com/v1beta/models/\(model):streamGenerateContent?alt=sse"
            guard let url = URL(string: urlString) else { throw AIError.api(trf("ชื่อโมเดลไม่ถูกต้อง: %@", req.model)) }
            var r = URLRequest(url: url)
            r.httpMethod = "POST"
            r.timeoutInterval = 600
            r.setValue("application/json", forHTTPHeaderField: "content-type")
            r.setValue(req.apiKey, forHTTPHeaderField: "x-goog-api-key")

            var generationConfig: [String: Any] = ["maxOutputTokens": req.maxTokens]
            if req.effort == "low" && req.model.contains("flash-lite") {
                // Quick question: skip thinking so the first words arrive sooner.
                generationConfig["thinkingConfig"] = ["thinkingBudget": 0]
            } else if req.showThinking {
                generationConfig["thinkingConfig"] = ["includeThoughts": true]
            }
            var body: [String: Any] = [
                "contents": geminiContents(req.messages),
                "generationConfig": generationConfig
            ]
            let system = req.system.trimmingCharacters(in: .whitespacesAndNewlines)
            if !system.isEmpty {
                body["systemInstruction"] = ["parts": [["text": system]]]
            }
            if req.webSearch {
                body["tools"] = [["google_search": [String: Any]()]]
            }
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
            return r
        }
    }

    private static func anthropicMessages(_ messages: [ChatMessage]) -> [[String: Any]] {
        var result: [[String: Any]] = []
        for m in messages {
            var content: [[String: Any]] = []
            for img in m.images {
                if let data = ImageStore.data(for: img) {
                    content.append([
                        "type": "image",
                        "source": [
                            "type": "base64",
                            "media_type": img.mediaType,
                            "data": data.base64EncodedString()
                        ]
                    ])
                }
            }
            for file in m.files {
                if file.isPDF, let data = FileStore.data(for: file) {
                    content.append([
                        "type": "document",
                        "title": file.displayName,
                        "source": [
                            "type": "base64",
                            "media_type": "application/pdf",
                            "data": data.base64EncodedString()
                        ]
                    ])
                } else if file.isText, let text = fileText(file), !text.isEmpty {
                    content.append([
                        "type": "document",
                        "title": file.displayName,
                        "source": [
                            "type": "text",
                            "media_type": "text/plain",
                            "data": text
                        ]
                    ])
                }
            }
            let text = m.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                content.append(["type": "text", "text": text])
            }
            if content.isEmpty { continue }

            let role = m.role == .user ? "user" : "assistant"
            if var last = result.last, (last["role"] as? String) == role,
               var lastContent = last["content"] as? [[String: Any]] {
                lastContent.append(contentsOf: content)
                last["content"] = lastContent
                result[result.count - 1] = last
            } else {
                result.append(["role": role, "content": content])
            }
        }
        return result
    }

    private static func geminiContents(_ messages: [ChatMessage]) -> [[String: Any]] {
        var result: [[String: Any]] = []
        for m in messages {
            var parts: [[String: Any]] = []
            for img in m.images {
                if let data = ImageStore.data(for: img) {
                    parts.append(["inlineData": ["mimeType": img.mediaType, "data": data.base64EncodedString()]])
                }
            }
            for file in m.files {
                if file.isPDF, let data = FileStore.data(for: file) {
                    parts.append(["inlineData": ["mimeType": "application/pdf", "data": data.base64EncodedString()]])
                } else if file.isText, let text = fileText(file), !text.isEmpty {
                    parts.append(["text": "File: \(file.displayName)\n```\n\(text)\n```"])
                }
            }
            let text = m.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                parts.append(["text": text])
            }
            if parts.isEmpty { continue }

            let role = m.role == .user ? "user" : "model"
            if var last = result.last, (last["role"] as? String) == role,
               var lastParts = last["parts"] as? [[String: Any]] {
                lastParts.append(contentsOf: parts)
                last["parts"] = lastParts
                result[result.count - 1] = last
            } else {
                result.append(["role": role, "parts": parts])
            }
        }
        return result
    }

    /// Text of an attached file. Spreadsheets (CSV/TSV) get exact statistics computed by the app first,
    /// so the model doesn't have to add up numbers itself.
    private static func fileText(_ file: FileAttachment) -> String? {
        guard let text = FileStore.text(for: file) else { return nil }
        if CSVAnalyzer.isTable(file.displayName), let stats = CSVAnalyzer.summary(text, name: file.displayName) {
            return stats + "\n--- Raw file content ---\n" + text
        }
        return text
    }

    /// Text-only chat history in OpenAI format (Groq can't read images or PDFs here).
    private static func openAIMessages(_ messages: [ChatMessage]) -> [[String: Any]] {
        var result: [[String: Any]] = []
        for m in messages {
            var text = m.text.trimmingCharacters(in: .whitespacesAndNewlines)
            for file in m.files {
                if file.isText, let content = fileText(file), !content.isEmpty {
                    text = "File: \(file.displayName)\n```\n\(content)\n```\n\n" + text
                } else if file.isPDF {
                    text = "[Attached PDF \"\(file.displayName)\" — not readable by this model]\n" + text
                }
            }
            if !m.images.isEmpty {
                text = "[\(m.images.count) image(s) attached — not visible to this model]\n" + text
            }
            if m.role == .assistant {
                text = ArtifactParser.stripArtifactsForHistory(text)
            }
            guard !text.isEmpty else { continue }
            let role = m.role == .user ? "user" : "assistant"
            if var last = result.last, (last["role"] as? String) == role, let prev = last["content"] as? String {
                last["content"] = prev + "\n\n" + text
                result[result.count - 1] = last
            } else {
                result.append(["role": role, "content": text])
            }
        }
        return result
    }

    /// Model ids available to this Groq key, for the model picker.
    static func listGroqModels(key: String) async throws -> [String] {
        var r = URLRequest(url: URL(string: "https://api.groq.com/openai/v1/models")!)
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        r.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw AIError.http(status, extractErrorMessage(String(data: data, encoding: .utf8) ?? ""))
        }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let items = json["data"] as? [[String: Any]] else { return [] }
        let skip = ["whisper", "tts", "guard", "embed", "orpheus", "playai"]
        return items.compactMap { $0["id"] as? String }
            .filter { id in !skip.contains { id.lowercased().contains($0) } }
            .sorted()
    }

    // MARK: - Parsing

    private static func parseOpenAI(_ json: [String: Any]) throws -> [StreamEvent] {
        if let err = json["error"] as? [String: Any] {
            throw AIError.api(err["message"] as? String ?? tr("เกิดข้อผิดพลาดจากเซิร์ฟเวอร์"))
        }
        guard let choices = json["choices"] as? [[String: Any]],
              let delta = choices.first?["delta"] as? [String: Any] else { return [] }
        var events: [StreamEvent] = []
        if let r = (delta["reasoning"] as? String) ?? (delta["reasoning_content"] as? String), !r.isEmpty {
            events.append(.thinking(r))
        }
        if let t = delta["content"] as? String, !t.isEmpty {
            events.append(.text(t))
        }
        return events
    }

    private static func parseGemini(_ json: [String: Any]) throws -> [StreamEvent] {
        if let err = json["error"] as? [String: Any] {
            throw AIError.api(err["message"] as? String ?? tr("เกิดข้อผิดพลาดจากเซิร์ฟเวอร์"))
        }
        guard let candidates = json["candidates"] as? [[String: Any]],
              let first = candidates.first
        else { return [] }

        var events: [StreamEvent] = []

        if let grounding = first["groundingMetadata"] as? [String: Any] {
            if let queries = grounding["webSearchQueries"] as? [String] {
                for q in queries where !q.isEmpty { events.append(.searching(q)) }
            }
            if let chunks = grounding["groundingChunks"] as? [[String: Any]] {
                let links: [SourceLink] = chunks.compactMap { chunk in
                    guard let web = chunk["web"] as? [String: Any],
                          let uri = web["uri"] as? String else { return nil }
                    return SourceLink(title: web["title"] as? String ?? uri, url: uri)
                }
                if !links.isEmpty { events.append(.sources(links)) }
            }
        }

        if let content = first["content"] as? [String: Any],
           let parts = content["parts"] as? [[String: Any]] {
            for part in parts {
                guard let text = part["text"] as? String else { continue }
                if (part["thought"] as? Bool) == true {
                    events.append(.thinking(text))
                } else {
                    events.append(.text(text))
                }
            }
        }
        return events
    }

    private static func extractErrorMessage(_ body: String) -> String {
        if let data = body.data(using: .utf8),
           let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let err = json["error"] as? [String: Any],
           let message = err["message"] as? String {
            return message
        }
        if let data = body.data(using: .utf8),
           let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]],
           let err = arr.first?["error"] as? [String: Any],
           let message = err["message"] as? String {
            return message
        }
        return String(body.prefix(300))
    }
}

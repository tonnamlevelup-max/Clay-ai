import Foundation

/// Deep Research: plan → several web searches → one long report with numbered sources.
extension ChatStore {

    func startDeepResearch(conversationID: UUID, settings: AppSettings, generateTitle: Bool) {
        guard let i = index(of: conversationID),
              let question = conversations[i].messages.last(where: { $0.role == .user })?.text else { return }
        let key = settings.apiKey(for: .gemini)
        let history = conversations[i].messages.filter { !$0.isError && !$0.isHidden }.suffix(8)

        let placeholder = ChatMessage(role: .assistant, text: "", modelName: "Deep Research")
        conversations[i].messages.append(placeholder)
        let messageID = placeholder.id
        isStreaming = true
        streamingMessageID = messageID

        streamTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            func log(_ line: String) {
                self.updateMessage(conversationID, messageID) { $0.thinking += ($0.thinking.isEmpty ? "" : "\n") + line }
            }
            guard !key.isEmpty else {
                self.finishStreaming(conversationID: conversationID, messageID: messageID,
                                     error: ResearchError.message(tr("Deep Research ต้องใช้ Gemini API key เพราะต้องค้นเว็บ (ตั้งค่า → API keys)")))
                return
            }

            func request(_ model: ModelOption, system: String, user: String, search: Bool, tokens: Int) -> ChatRequest {
                ChatRequest(model: model.id, provider: .gemini, apiKey: key, system: system,
                            messages: [ChatMessage(role: .user, text: user)],
                            maxTokens: tokens, showThinking: false, webSearch: search)
            }

            let context = history.dropLast().map { m in
                (m.role == .user ? "User: " : "Assistant: ") + String(ArtifactParser.stripArtifacts(m.text).prefix(600))
            }.joined(separator: "\n")

            // 1. Plan
            log(tr("📋 วางแผนการค้นคว้า…"))
            let planSystem = """
            You plan web research. Break the user's request into 5 to 7 focused web search questions that together \
            cover it fully (background, latest facts and numbers, different viewpoints, comparisons, risks). \
            Write each question on its own line starting with "- ", in the language that will give the best results. \
            Reply with the list only.
            """
            var questions: [String] = []
            if let plan = try? await AIService.complete(request(.hydrogen, system: planSystem,
                                                                 user: (context.isEmpty ? "" : "Earlier chat:\n\(context)\n\n") + "Request: \(question)",
                                                                 search: false, tokens: 1200)) {
                questions = plan.components(separatedBy: "\n")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { $0.hasPrefix("- ") || $0.hasPrefix("* ") || ($0.first?.isNumber ?? false) }
                    .map { line in String(line.drop { ch in ch == "-" || ch == "*" || ch == "." || ch == ")" || ch.isNumber || ch == " " }) }
                    .filter { $0.count > 3 }
            }
            if questions.isEmpty { questions = [question] }
            questions = Array(questions.prefix(7))
            if Task.isCancelled { self.finishStreaming(conversationID: conversationID, messageID: messageID, error: CancellationError()); return }

            // 2. Search each question
            var findings: [(String, String)] = []
            var sources: [SourceLink] = []
            let searchSystem = """
            You are a careful research assistant. Search the web and answer the question with concrete facts, \
            numbers, dates and names. Note where sources disagree. Be concise (at most 250 words). No preamble.
            """
            for (n, q) in questions.enumerated() {
                if Task.isCancelled { break }
                log(trf("🔎 (%@/%@) %@", n + 1, questions.count, q))
                self.updateMessage(conversationID, messageID) { m in
                    if !m.searchQueries.contains(q) { m.searchQueries.append(q) }
                }
                var text = ""
                var found = 0
                do {
                    for try await event in AIService.stream(request(.flashLite, system: searchSystem, user: q, search: true, tokens: 1500)) {
                        switch event {
                        case .text(let t): text += t
                        case .sources(let links):
                            for link in links where !sources.contains(where: { $0.url == link.url }) {
                                sources.append(link)
                                found += 1
                            }
                        default: break
                        }
                    }
                } catch {
                    if Task.isCancelled { break }
                    log(trf("   ⚠️ ค้นไม่สำเร็จ: %@", error.localizedDescription))
                }
                if !text.isEmpty { findings.append((q, text)) }
                let snapshot = sources
                self.updateMessage(conversationID, messageID) { $0.sources = snapshot }
                if found > 0 { log(trf("   ✓ ได้ %@ แหล่งใหม่", found)) }
            }

            if Task.isCancelled || findings.isEmpty {
                self.finishStreaming(conversationID: conversationID, messageID: messageID,
                                     error: Task.isCancelled ? CancellationError() : ResearchError.message(tr("ค้นข้อมูลไม่สำเร็จ ลองใหม่อีกครั้ง")))
                return
            }

            // 3. Write the report
            log(trf("✍️ กำลังเขียนรายงานจาก %@ แหล่ง…", sources.count))
            let sourceList = sources.prefix(40).enumerated().map { "[\($0.offset + 1)] \($0.element.title) — \($0.element.url)" }
                .joined(separator: "\n")
            let notes = findings.map { "### \($0.0)\n\($0.1)" }.joined(separator: "\n\n")
            let reportSystem = """
            You write deep research reports. Using ONLY the research notes and sources given, write a thorough, \
            well-organised report that answers the user's request. Write in the same language as the request.
            Structure: a short summary of the key findings first, then sections with Markdown headings, tables \
            where they help compare things, and a conclusion or recommendations. Cite facts with the source \
            numbers in square brackets like [3]. Say clearly when information is uncertain or sources disagree. \
            End with a "Sources" section (in the user's language) listing the sources you cited as \
            "[n] [title](url)". Do not invent sources.
            """
            let reportUser = """
            Request: \(question)

            Research notes:
            \(notes)

            Sources:
            \(sourceList)
            """
            var failure: Error?
            do {
                for try await event in AIService.stream(request(.hydrogen, system: reportSystem, user: reportUser, search: false, tokens: 8000)) {
                    if case .text(let t) = event { self.updateMessage(conversationID, messageID) { $0.text += t } }
                }
            } catch {
                failure = error
            }
            // Hydrogen failed before writing: try Flash-Lite once.
            if failure != nil, !Task.isCancelled, (self.message(conversationID, messageID)?.text.isEmpty ?? true) {
                failure = nil
                do {
                    for try await event in AIService.stream(request(.flashLite, system: reportSystem, user: reportUser, search: false, tokens: 8000)) {
                        if case .text(let t) = event { self.updateMessage(conversationID, messageID) { $0.text += t } }
                    }
                } catch { failure = error }
            }
            log(tr("✅ เสร็จแล้ว"))
            self.finishStreaming(conversationID: conversationID, messageID: messageID, error: failure)
            if generateTitle && failure == nil {
                self.makeTitle(conversationID: conversationID,
                               request: request(.flashLite, system: "", user: question, search: false, tokens: 200))
            }
        }
    }
}

enum ResearchError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
}

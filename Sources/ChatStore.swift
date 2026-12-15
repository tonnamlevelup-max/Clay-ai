import Foundation
import UIKit
import SwiftUI

enum ImageStore {
    static var directory: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Downscales and stores an image as JPEG. Returns nil if the data is not an image.
    static func save(imageData: Data) -> ImageAttachment? {
        guard let image = UIImage(data: imageData) else { return nil }
        let resized = image.resized(maxDimension: 1568)
        guard let jpeg = resized.jpegData(compressionQuality: 0.82) else { return nil }
        let name = UUID().uuidString + ".jpg"
        do {
            try jpeg.write(to: directory.appendingPathComponent(name))
            return ImageAttachment(fileName: name, mediaType: "image/jpeg")
        } catch {
            return nil
        }
    }

    static func data(for attachment: ImageAttachment) -> Data? {
        try? Data(contentsOf: directory.appendingPathComponent(attachment.fileName))
    }

    static func image(for attachment: ImageAttachment) -> UIImage? {
        guard let d = data(for: attachment) else { return nil }
        return UIImage(data: d)
    }

    static func delete(_ attachment: ImageAttachment) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(attachment.fileName))
    }
}

enum FileStore {
    static let maxPDFBytes = 25 * 1024 * 1024
    static let maxTextBytes = 2 * 1024 * 1024

    enum ImportError: LocalizedError {
        case tooLarge(String)
        case unsupported(String)
        case unreadable(String)

        var errorDescription: String? {
            switch self {
            case .tooLarge(let n): return trf("ไฟล์ %@ ใหญ่เกินไป (PDF ไม่เกิน 25 MB, ไฟล์ข้อความไม่เกิน 2 MB)", n)
            case .unsupported(let n): return trf("ยังไม่รองรับไฟล์ %@ (รองรับ PDF และไฟล์ข้อความ เช่น .txt .md .csv .json และไฟล์โค้ด)", n)
            case .unreadable(let n): return trf("เปิดไฟล์ %@ ไม่ได้", n)
            }
        }
    }

    static var directory: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("files", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Copies a user-picked file into the app. PDF and UTF-8 text are supported.
    static func importFile(at url: URL) throws -> FileAttachment {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let name = url.lastPathComponent
        guard let data = try? Data(contentsOf: url) else { throw ImportError.unreadable(name) }
        let ext = url.pathExtension.lowercased()

        if ext == "pdf" {
            guard data.count <= maxPDFBytes else { throw ImportError.tooLarge(name) }
            return try store(data, ext: "pdf", displayName: name, mediaType: "application/pdf", isText: false)
        }

        guard String(data: data, encoding: .utf8) != nil else { throw ImportError.unsupported(name) }
        guard data.count <= maxTextBytes else { throw ImportError.tooLarge(name) }
        return try store(data, ext: "txt", displayName: name, mediaType: "text/plain", isText: true)
    }

    private static func store(_ data: Data, ext: String, displayName: String, mediaType: String, isText: Bool) throws -> FileAttachment {
        let stored = UUID().uuidString + "." + ext
        do {
            try data.write(to: directory.appendingPathComponent(stored))
        } catch {
            throw ImportError.unreadable(displayName)
        }
        return FileAttachment(storedName: stored, displayName: displayName, mediaType: mediaType, isText: isText, size: data.count)
    }

    static func data(for file: FileAttachment) -> Data? {
        try? Data(contentsOf: directory.appendingPathComponent(file.storedName))
    }

    static func text(for file: FileAttachment) -> String? {
        guard let d = data(for: file) else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func delete(_ file: FileAttachment) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(file.storedName))
    }
}

extension UIImage {
    func resized(maxDimension: CGFloat) -> UIImage {
        let largest = max(size.width, size.height)
        guard largest > maxDimension else { return self }
        let scale = maxDimension / largest
        let newSize = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: newSize, format: format).image { _ in
            self.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}

final class ChatStore: ObservableObject {
    @Published var conversations: [Conversation] = []
    @Published var currentID: UUID?
    @Published var isStreaming = false
    @Published var streamingMessageID: UUID?
    @Published var projects: [Project] = []
    @Published var memories: [MemoryItem] = []
    @Published var skills: [Skill] = []
    /// Project for the next new chat (set when starting a chat from a project).
    @Published var pendingProjectID: UUID?
    /// Short-lived notice shown when the AI remembers something new.
    @Published var memoryToast: String?
    /// The next new chat will be incognito.
    @Published var incognitoMode = false

    var streamTask: Task<Void, Never>?
    /// Agent: a message or e-mail waiting for the user to send.
    @Published var composeRequest: ComposeRequest?
    /// Agent: messages whose actions are running right now.
    @Published private(set) var runningActionMessages: Set<UUID> = []
    /// Agent: lookup → answer rounds in a row, so a confused model can't loop forever.
    private var agentRounds: [UUID: Int] = [:]

    private static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("conversations.json")
    }

    init() {
        load()
        projects = Self.read([Project].self, from: "projects.json") ?? []
        memories = Self.read([MemoryItem].self, from: "memory.json") ?? []
        skills = Self.read([Skill].self, from: "skills.json") ?? BuiltInSkills.all
    }

    // MARK: - Accessors

    var current: Conversation? {
        guard let id = currentID else { return nil }
        return conversations.first { $0.id == id }
    }

    var sortedConversations: [Conversation] {
        conversations.filter { !$0.isIncognito }.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// True while an incognito chat is open or about to start.
    var isIncognitoActive: Bool {
        current?.isIncognito ?? incognitoMode
    }

    func setIncognito(_ on: Bool) {
        stop()
        currentID = nil
        pendingProjectID = nil
        incognitoMode = on
        discardIncognito(except: nil)
    }

    private func discardIncognito(except keep: UUID?) {
        let gone = conversations.filter { $0.isIncognito && $0.id != keep }
        for c in gone {
            for m in c.messages {
                for img in m.images { ImageStore.delete(img) }
                for f in m.files { FileStore.delete(f) }
            }
        }
        conversations.removeAll { $0.isIncognito && $0.id != keep }
    }

    func index(of id: UUID) -> Int? {
        conversations.firstIndex { $0.id == id }
    }

    // MARK: - Conversation management

    func newChat(projectID: UUID? = nil) {
        stop()
        currentID = nil
        pendingProjectID = projectID
        incognitoMode = false
        discardIncognito(except: nil)
    }

    func select(_ id: UUID) {
        if currentID != id { stop() }
        currentID = id
        pendingProjectID = nil
        incognitoMode = false
        discardIncognito(except: id)
    }

    /// Project of the open chat, or of the chat about to be started.
    var activeProject: Project? {
        let pid = current?.projectID ?? (current == nil ? pendingProjectID : nil)
        guard let pid = pid else { return nil }
        return projects.first { $0.id == pid }
    }

    func project(_ id: UUID?) -> Project? {
        guard let id = id else { return nil }
        return projects.first { $0.id == id }
    }

    func conversations(in projectID: UUID) -> [Conversation] {
        sortedConversations.filter { $0.projectID == projectID }
    }

    func setTheme(_ theme: ChatTheme, for conversationID: UUID) {
        guard let i = index(of: conversationID) else { return }
        conversations[i].theme = theme == .clay ? nil : theme.rawValue
        save()
    }

    /// Sets or clears (nil) the reaction on a message.
    func setReaction(_ reaction: String?, message messageID: UUID, in conversationID: UUID) {
        guard let i = index(of: conversationID),
              let mi = conversations[i].messages.firstIndex(where: { $0.id == messageID }) else { return }
        conversations[i].messages[mi].reaction = reaction
        save()
    }

    func move(_ conversationID: UUID, to projectID: UUID?) {
        guard let i = index(of: conversationID) else { return }
        conversations[i].projectID = projectID
        save()
    }

    // MARK: - Projects

    @discardableResult
    func createProject(name: String, emoji: String, instructions: String) -> Project {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = Project(name: trimmed.isEmpty ? tr("โปรเจกต์ใหม่") : trimmed, emoji: emoji, instructions: instructions)
        projects.insert(p, at: 0)
        saveProjects()
        return p
    }

    func updateProject(_ project: Project) {
        guard let i = projects.firstIndex(where: { $0.id == project.id }) else { return }
        projects[i] = project
        saveProjects()
    }

    func addFiles(_ files: [FileAttachment], toProject id: UUID) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        projects[i].files.append(contentsOf: files)
        saveProjects()
    }

    func removeFile(_ file: FileAttachment, fromProject id: UUID) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        projects[i].files.removeAll { $0.id == file.id }
        FileStore.delete(file)
        saveProjects()
    }

    /// Deletes a project. Its chats are kept and become normal chats.
    func deleteProject(_ id: UUID) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        for f in projects[i].files { FileStore.delete(f) }
        projects.remove(at: i)
        for ci in conversations.indices where conversations[ci].projectID == id {
            conversations[ci].projectID = nil
        }
        if pendingProjectID == id { pendingProjectID = nil }
        if memories.contains(where: { $0.projectID == id }) {
            memories.removeAll { $0.projectID == id }
            saveMemories()
        }
        saveProjects()
        save()
    }

    // MARK: - Skills

    func skill(_ id: UUID?) -> Skill? {
        guard let id = id else { return nil }
        return skills.first { $0.id == id }
    }

    /// Enabled skills whose command or name matches what's typed after "/".
    func skillMatches(_ query: String) -> [Skill] {
        let q = query.lowercased()
        let enabled = skills.filter { $0.isEnabled }
        guard !q.isEmpty else { return enabled.sorted { $0.command < $1.command } }
        let starts = enabled.filter { $0.command.hasPrefix(q) }.sorted { $0.command < $1.command }
        let rest = enabled.filter { !$0.command.hasPrefix(q) && ($0.command.contains(q) || $0.name.lowercased().contains(q)
                                                                  || $0.summary.lowercased().contains(q)) }
        return starts + rest
    }

    func addSkill(_ skill: Skill) {
        var s = skill
        var cmd = s.command.isEmpty ? "skill" : s.command
        var n = 2
        while skills.contains(where: { $0.command == cmd }) {
            cmd = "\(s.command)\(n)"
            n += 1
        }
        s.command = cmd
        skills.append(s)
        saveSkills()
    }

    func updateSkill(_ skill: Skill) {
        guard let i = skills.firstIndex(where: { $0.id == skill.id }) else { return }
        skills[i] = skill
        saveSkills()
    }

    func deleteSkill(_ id: UUID) {
        guard let i = skills.firstIndex(where: { $0.id == id }) else { return }
        for f in skills[i].files { FileStore.delete(f) }
        skills.remove(at: i)
        saveSkills()
    }

    func restoreBuiltInSkills() {
        for b in BuiltInSkills.all where !skills.contains(where: { $0.isBuiltIn && $0.command == b.command }) {
            skills.append(b)
        }
        saveSkills()
    }

    func saveSkills() { Self.write(skills, to: "skills.json") }

    // MARK: - Memory

    func addMemory(_ text: String, projectID: UUID? = nil) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !memories.contains(where: { $0.text.lowercased() == t.lowercased() }) else { return }
        memories.append(MemoryItem(text: t, projectID: projectID))
        if memories.count > 150 { memories.removeFirst(memories.count - 150) }
        saveMemories()
    }

    /// Memories that apply to a chat: everything general, plus the facts of its project.
    func memoryItems(for projectID: UUID?) -> [MemoryItem] {
        memories.filter { $0.projectID == nil || ($0.projectID != nil && $0.projectID == projectID) }
    }

    func memoryBlock(projectID: UUID?) -> String {
        let list = memoryItems(for: projectID)
        guard !list.isEmpty else { return "" }
        let general = list.filter { $0.projectID == nil }
        let proj = list.filter { $0.projectID != nil }
        var out = ""
        if !general.isEmpty {
            out += "\n\nWhat you remember about the user from previous chats (use it naturally when relevant; don't list it or mention having memory unless asked):\n"
            out += general.map { "- " + $0.text }.joined(separator: "\n")
        }
        if !proj.isEmpty {
            out += "\n\nWhat you remember about this project from its earlier chats:\n"
            out += proj.map { "- " + $0.text }.joined(separator: "\n")
        }
        return out
    }

    func updateMemory(_ item: MemoryItem) {
        guard let i = memories.firstIndex(where: { $0.id == item.id }) else { return }
        memories[i] = item
        memories[i].updatedAt = Date()
        saveMemories()
    }

    func deleteMemory(_ id: UUID) {
        memories.removeAll { $0.id == id }
        saveMemories()
    }

    func clearMemories() {
        memories.removeAll()
        saveMemories()
    }

    func delete(_ id: UUID) {
        if currentID == id {
            stop()
            currentID = nil
        }
        if let i = index(of: id) {
            for m in conversations[i].messages {
                for img in m.images { ImageStore.delete(img) }
                for f in m.files { FileStore.delete(f) }
            }
            conversations.remove(at: i)
        }
        save()
    }

    func rename(_ id: UUID, to title: String) {
        guard let i = index(of: id) else { return }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        conversations[i].title = t.isEmpty ? tr("แชตใหม่") : t
        save()
    }

    func toggleStar(_ id: UUID) {
        guard let i = index(of: id) else { return }
        conversations[i].isStarred.toggle()
        save()
    }

    func deleteAll() {
        stop()
        for c in conversations {
            for m in c.messages {
                for img in m.images { ImageStore.delete(img) }
                for f in m.files { FileStore.delete(f) }
            }
        }
        conversations.removeAll()
        currentID = nil
        save()
    }

    // MARK: - Agent

    private weak var agentSettings: AppSettings?

    private func settings_agentEnabled() -> Bool { (agentSettings ?? fallbackSettings)?.agentEnabled ?? false }

    func isRunningActions(_ messageID: UUID) -> Bool { runningActionMessages.contains(messageID) }

    /// Tells the model how its earlier actions went, so it doesn't repeat or misreport them.
    private static func withActionResults(_ m: ChatMessage) -> ChatMessage {
        guard m.role == .assistant, !m.actionResults.isEmpty else { return m }
        var copy = m
        let notes = m.actionResults.keys.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }.compactMap { key -> String? in
            guard let r = m.actionResults[key] else { return nil }
            let state = r.undone ? "undone by the user" : (r.status == .done ? "done" : (r.status == .ready ? "waiting for the user to tap" : "failed"))
            return "action #\(key): \(state)" + (r.detail.isEmpty ? "" : " (\(r.detail))")
        }
        copy.text += "\n\n[Clay app: \(notes.joined(separator: "; "))]"
        return copy
    }

    /// Pictures the user sent (or Clay made) before this message, newest first. Used by image editing.
    func recentImages(before messageID: UUID) -> [ImageAttachment] {
        guard let loc = locate(messageID) else { return [] }
        var out: [ImageAttachment] = []
        for m in conversations[loc.conv].messages[..<loc.msg].reversed() {
            if m.role == .user { out += m.images.reversed() }
            for (_, r) in m.actionResults.sorted(by: { (Int($0.key) ?? 0) > (Int($1.key) ?? 0) }) { out += r.images }
            if out.count >= 6 { break }
        }
        return out
    }

    private func locate(_ messageID: UUID) -> (conv: Int, msg: Int)? {
        for (ci, c) in conversations.enumerated() {
            if let mi = c.messages.firstIndex(where: { $0.id == messageID }) { return (ci, mi) }
        }
        return nil
    }

    private func setResult(_ result: AgentResult, messageID: UUID, index: Int) {
        guard let loc = locate(messageID) else { return }
        conversations[loc.conv].messages[loc.msg].actionResults[String(index)] = result
    }

    /// Runs the actions in a reply that just finished, then hands any lookup results back to the AI.
    private func messageHasImageAction(_ messageID: UUID) -> Bool {
        guard let loc = locate(messageID) else { return false }
        return conversations[loc.conv].messages[loc.msg].text.contains("type=\"image")
    }

    private func runAgentActions(conversationID: UUID, messageID: UUID) {
        guard let settings = agentSettings ?? fallbackSettings, let loc = locate(messageID) else { return }
        let message = conversations[loc.conv].messages[loc.msg]
        guard message.role == .assistant, !message.isError else { return }
        let actions = ArtifactParser.actions(in: message.text)
            .filter { $0.isComplete && message.actionResults[String($0.index)] == nil }
        guard !actions.isEmpty else { return }

        runningActionMessages.insert(messageID)
        Task { @MainActor in
            var reports: [String] = []
            var opened = false
            var anyDone = false
            for action in actions {
                let allowOpen = settings.agentAutoOpen && !opened
                let outcome = await AgentExecutor.shared.run(action, settings: settings, allowOpen: allowOpen,
                                                             key: "\(messageID.uuidString)#\(action.index)")
                if outcome.opened { opened = true }
                if outcome.result.status == .done && !action.kind.isRead { anyDone = true }
                if let compose = outcome.compose { self.composeRequest = compose }
                self.setResult(outcome.result, messageID: messageID, index: action.index)
                if action.kind.isRead, let report = outcome.report {
                    reports.append("Result of action #\(action.index) (\(action.type)):\n\(report)")
                }
            }
            self.runningActionMessages.remove(messageID)
            if anyDone { UINotificationFeedbackGenerator().notificationOccurred(.success) }
            self.save()

            // Lookups: give the results to the AI so it can answer (at most 3 rounds in a row).
            let rounds = self.agentRounds[conversationID, default: 0]
            guard !reports.isEmpty, rounds < 3, !self.isStreaming, let ci = self.index(of: conversationID) else { return }
            self.agentRounds[conversationID] = rounds + 1
            var hidden = ChatMessage(role: .user, text: AgentPrompt.resultsMessage(reports))
            hidden.isHidden = true
            self.conversations[ci].messages.append(hidden)
            self.save()
            self.startStreaming(conversationID: conversationID, settings: settings, generateTitle: false)
        }
    }

    /// The user tapped a button on an action card (open, retry, run).
    @MainActor
    func performAction(messageID: UUID, index: Int) async {
        guard let settings = agentSettings ?? fallbackSettings,
              let loc = locate(messageID),
              let action = ArtifactParser.actions(in: conversations[loc.conv].messages[loc.msg].text)
                .first(where: { $0.index == index }) else { return }
        let outcome = await AgentExecutor.shared.run(action, settings: settings, allowOpen: true,
                                                     key: "\(messageID.uuidString)#\(index)", confirmed: true)
        if let compose = outcome.compose { composeRequest = compose }
        setResult(outcome.result, messageID: messageID, index: index)
        save()

        // A lookup or connector result the user just allowed: hand it to the AI so it can continue.
        if action.kind.isRead, let report = outcome.report, !isStreaming,
           let loc2 = locate(messageID), loc2.msg == conversations[loc2.conv].messages.count - 1 {
            let conversationID = conversations[loc2.conv].id
            var hidden = ChatMessage(role: .user, text: AgentPrompt.resultsMessage(["Result of action #\(index) (\(action.type)):\n\(report)"]))
            hidden.isHidden = true
            conversations[loc2.conv].messages.append(hidden)
            save()
            startStreaming(conversationID: conversationID, settings: settings, generateTitle: false)
        }
    }

    func undoAction(messageID: UUID, index: Int) {
        guard let loc = locate(messageID) else { return }
        let message = conversations[loc.conv].messages[loc.msg]
        guard var result = message.actionResults[String(index)], let undoID = result.undoID,
              let action = ArtifactParser.actions(in: message.text).first(where: { $0.index == index }) else { return }
        Task { @MainActor in
            if AgentExecutor.shared.undo(action.kind, id: undoID) {
                result.undone = true
                self.setResult(result, messageID: messageID, index: index)
                self.save()
            }
        }
    }

    /// Set by the app so cards on old messages can still run actions.
    weak var fallbackSettings: AppSettings?

    // MARK: - Search past chats

    /// Keyword search over saved chats (not the current one), with short excerpts around each hit.
    func searchChats(_ query: String) -> (report: String, count: Int) {
        let q = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return ("(empty query)", 0) }
        var terms = q.split(whereSeparator: { $0.isWhitespace }).map(String.init).filter { $0.count >= 2 }
        if !terms.contains(q) { terms.insert(q, at: 0) }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "d MMM yyyy"

        struct Hit { let conv: Conversation; let score: Int; let excerpts: [String] }
        var hits: [Hit] = []
        for conv in conversations where conv.id != currentID && !conv.isIncognito {
            var score = 0
            let title = conv.title.lowercased()
            for t in terms where title.contains(t) { score += t == q ? 6 : 3 }
            var excerpts: [String] = []
            for m in conv.messages where !m.isHidden && !m.isError {
                let text = ArtifactParser.stripArtifacts(m.text)
                let lower = text.lowercased()
                guard let term = terms.first(where: { lower.contains($0) }) else { continue }
                score += term == q ? 3 : 1
                if excerpts.count < 3, let range = lower.range(of: term) {
                    let offset = lower.distance(from: lower.startIndex, to: range.lowerBound)
                    let chars = Array(text)
                    let from = min(chars.count, max(0, offset - 160))
                    let to = min(chars.count, offset + term.count + 220)
                    guard from < to else { continue }
                    let snippet = String(chars[from..<to]).replacingOccurrences(of: "\n", with: " ")
                    excerpts.append((m.role == .user ? "User: " : "Clay: ") + (from > 0 ? "…" : "") + snippet + (to < chars.count ? "…" : ""))
                }
            }
            if score > 0 { hits.append(Hit(conv: conv, score: score, excerpts: excerpts)) }
        }
        let top = hits.sorted { $0.score == $1.score ? $0.conv.updatedAt > $1.conv.updatedAt : $0.score > $1.score }.prefix(5)
        guard !top.isEmpty else { return ("No past chats match \"\(query)\".", 0) }
        var lines = ["Past chats matching \"\(query)\":"]
        for h in top {
            lines.append("\n• \"\(h.conv.title)\" (\(formatter.string(from: h.conv.updatedAt)))")
            lines.append(contentsOf: h.excerpts.map { "  " + $0 })
        }
        return (lines.joined(separator: "\n"), top.count)
    }

    // MARK: - Live voice

    /// Memory, project and the recent chat, so a voice call picks up where the chat left off.
    func voiceExtras(settings: AppSettings) -> String {
        var extras = ""
        let conv = current
        let incognito = conv?.isIncognito ?? incognitoMode
        if settings.memoryEnabled && !incognito {
            extras += memoryBlock(projectID: conv?.projectID ?? pendingProjectID)
        }
        if let project = project(conv?.projectID ?? pendingProjectID) {
            extras += "\n\nThis chat belongs to the user's project \"\(project.name)\"."
            let instructions = project.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
            if !instructions.isEmpty { extras += "\nProject instructions:\n\(instructions)" }
        }
        let recent = (conv?.messages ?? []).filter { !$0.isError && !$0.text.isEmpty }.suffix(12)
        if !recent.isEmpty {
            extras += "\n\nThe conversation so far (continue from it naturally):\n"
            for m in recent {
                let text = ArtifactParser.stripArtifacts(m.text)
                let short = text.count > 400 ? String(text.prefix(400)) + "…" : text
                extras += (m.role == .user ? "User: " : "Clay: ") + short + "\n"
            }
        }
        return extras
    }

    /// Saves one spoken exchange from a live voice call into the current chat.
    func appendVoiceTurn(user: String, assistant: String, modelName: String) {
        let convID: UUID
        if let id = currentID, index(of: id) != nil {
            convID = id
        } else {
            var c = Conversation()
            c.projectID = incognitoMode ? nil : pendingProjectID
            c.isIncognito = incognitoMode
            pendingProjectID = nil
            c.title = Self.fallbackTitle(from: user.isEmpty ? tr("คุยด้วยเสียง") : user)
            conversations.append(c)
            convID = c.id
            currentID = c.id
        }
        guard let i = index(of: convID) else { return }
        if !user.isEmpty {
            conversations[i].messages.append(ChatMessage(role: .user, text: user))
        }
        if !assistant.isEmpty {
            conversations[i].messages.append(ChatMessage(role: .assistant, text: assistant, modelName: modelName))
        }
        conversations[i].updatedAt = Date()
        save()
    }

    // MARK: - Messaging

    func send(text: String, images: [ImageAttachment], files: [FileAttachment] = [], skillID: UUID? = nil, settings: AppSettings) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !images.isEmpty || !files.isEmpty, !isStreaming else { return }

        let convID: UUID
        if let id = currentID, index(of: id) != nil {
            convID = id
        } else {
            var c = Conversation()
            c.projectID = incognitoMode ? nil : pendingProjectID
            c.isIncognito = incognitoMode
            pendingProjectID = nil
            c.title = Self.fallbackTitle(from: trimmed.isEmpty ? (files.first?.displayName ?? "") : trimmed)
            conversations.append(c)
            convID = c.id
            currentID = c.id
        }
        guard let i = index(of: convID) else { return }

        let isFirst = conversations[i].messages.isEmpty
        agentRounds[convID] = 0
        var userMessage = ChatMessage(role: .user, text: trimmed, images: images, files: files)
        userMessage.skillID = skillID
        conversations[i].messages.append(userMessage)
        conversations[i].updatedAt = Date()
        save()

        startStreaming(conversationID: convID, settings: settings, generateTitle: isFirst)
    }

    /// Removes the last assistant reply and asks again.
    /// Asks again for the last reply. The old answer is kept so you can flip back with ‹ ›.
    func regenerate(settings: AppSettings) {
        guard !isStreaming, let id = currentID, let i = index(of: id) else { return }
        var previous: [String] = []
        while let last = conversations[i].messages.last, last.role == .assistant {
            if previous.isEmpty && !last.isError {
                previous = last.variants.isEmpty ? [last.text] : last.variants
            }
            conversations[i].messages.removeLast()
        }
        guard !conversations[i].messages.isEmpty else { return }
        startStreaming(conversationID: id, settings: settings, generateTitle: false, previousVariants: previous)
    }

    func selectVariant(_ variant: Int, message messageID: UUID) {
        guard let id = currentID, let i = index(of: id),
              let mi = conversations[i].messages.firstIndex(where: { $0.id == messageID }) else { return }
        let variants = conversations[i].messages[mi].variants
        guard variants.indices.contains(variant) else { return }
        conversations[i].messages[mi].variantIndex = variant
        conversations[i].messages[mi].text = variants[variant]
        save()
    }

    /// Replaces a user message's text, drops everything after it and asks again.
    func edit(messageID: UUID, newText: String, settings: AppSettings) {
        guard !isStreaming, let id = currentID, let i = index(of: id),
              let mi = conversations[i].messages.firstIndex(where: { $0.id == messageID }) else { return }
        let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !conversations[i].messages[mi].images.isEmpty
                || !conversations[i].messages[mi].files.isEmpty else { return }

        let removed = conversations[i].messages[(mi + 1)...]
        for m in removed { for img in m.images { ImageStore.delete(img) }
                for f in m.files { FileStore.delete(f) } }
        conversations[i].messages.removeSubrange((mi + 1)...)
        conversations[i].messages[mi].text = trimmed
        conversations[i].updatedAt = Date()
        save()
        startStreaming(conversationID: id, settings: settings, generateTitle: false)
    }

    func stop() {
        streamTask?.cancel()
        streamTask = nil
    }

    private var pendingVariants: [UUID: [String]] = [:]

    private func startStreaming(conversationID: UUID, settings: AppSettings, generateTitle: Bool, previousVariants: [String] = []) {
        guard let i = index(of: conversationID) else { return }
        if settings.deepResearch, previousVariants.isEmpty,
           let last = conversations[i].messages.last, last.role == .user,
           !last.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            startDeepResearch(conversationID: conversationID, settings: settings, generateTitle: generateTitle)
            return
        }
        agentSettings = settings
        var history = conversations[i].messages.filter { !$0.isError }.map(Self.withActionResults)
        let project = self.project(conversations[i].projectID)
        let route = settings.route(for: history)
        let model = route.primary
        let isAuto = settings.currentModel.isAuto
        // Quick question on a fast model: send only the recent part of the chat so the reply starts sooner.
        var leanNote = ""
        if isAuto && route.kind == .quick && history.count > 12 {
            history = Array(history.suffix(12))
            while let first = history.first, first.role != .user { history.removeFirst() }
            let summary = conversations[i].contextSummary
            if !summary.isEmpty {
                leanNote = "\n\nSummary of the earlier part of this conversation:\n" + summary
            }
        }
        let needs = PromptNeeds.detect(history)
        let wantsLocation = settings.locationEnabled && settings.agentEnabled && PromptNeeds.wantsLocation(history)

        // Memory and project context, added after the base prompt for whichever model answers.
        var extras = ""
        var knowledgeCount = 0
        if settings.memoryEnabled && !conversations[i].isIncognito {
            extras += memoryBlock(projectID: conversations[i].projectID)
        }
        if let project = project {
            extras += "\n\nThis chat belongs to the user's project \"\(project.name)\"."
            let instructions = project.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
            if !instructions.isEmpty {
                extras += "\nProject instructions (follow them in every reply):\n\(instructions)"
            }
            let others = conversations(in: project.id)
                .filter { $0.id != conversationID && !$0.brief.isEmpty }
                .prefix(10)
            if !others.isEmpty {
                extras += "\nOther chats in this project (background only; bring them up when relevant):\n"
                extras += others.map { "- \"\($0.title)\": \($0.brief)" }.joined(separator: "\n")
            }
            if !project.files.isEmpty {
                extras += "\nThe project's reference files are attached at the start of the conversation. Use them as background knowledge."
                let knowledge = ChatMessage(role: .user,
                                            text: trf("[ไฟล์อ้างอิงของโปรเจกต์ %@]", project.name),
                                            files: project.files)
                history.insert(knowledge, at: 0)
                knowledgeCount = 1
            }
        }

        let usedSkillIDs = Set(history.compactMap { $0.skillID })
        let activeSkills = skills.filter { usedSkillIDs.contains($0.id) }
        let autoSkills = settings.skillsAuto ? skills.filter { $0.isEnabled && !usedSkillIDs.contains($0.id) } : []
        extras += SkillPrompt.block(active: activeSkills, automatic: autoSkills)

        func label(_ m: ModelOption, backup: Bool = false) -> String {
            guard isAuto else { return m.name }
            return "Auto · \(m.name) · " + (backup ? tr("สำรอง") : route.kind.label)
        }

        func makeRequest(_ m: ModelOption) -> ChatRequest {
            ChatRequest(
                model: m.id,
                provider: m.provider,
                apiKey: settings.apiKey(for: m.provider),
                system: settings.composedSystemPrompt(for: m, needs: needs) + extras + leanNote,
                messages: history,
                maxTokens: settings.maxTokens,
                showThinking: settings.showThinking,
                webSearch: settings.webSearch && m.provider.supportsWebSearch,
                effort: route.effort
            )
        }

        let placeholder = ChatMessage(role: .assistant, text: "", modelName: label(model))
        conversations[i].messages.append(placeholder)
        let messageID = placeholder.id
        if !previousVariants.isEmpty { pendingVariants[messageID] = previousVariants }

        let firstRequest = makeRequest(model)
        // Auto mode: up to two backup models, tried in order if one fails before writing anything.
        let backups: [(ChatRequest, String)] = route.fallbacks.map { (makeRequest($0), label($0, backup: true)) }

        isStreaming = true
        streamingMessageID = messageID
        let kCount = knowledgeCount

        streamTask = Task { @MainActor [weak self] in
            var request = firstRequest
            var queue = backups
            var failure: Error?

            // "Near me", weather, directions: add where the user is (asks for permission the first time).
            if wantsLocation, let place = await LocationProvider.shared.context() {
                request.system += "\n\n" + place
                for k in queue.indices { queue[k].0.system += "\n\n" + place }
            }

            while true {
                failure = nil
                // Long chat: condense older messages so this model still gets the whole story.
                if let self = self {
                    request = await self.fitContext(request, conversationID: conversationID, knowledgeCount: kCount)
                }
                do {
                    for try await event in AIService.stream(request) {
                        guard let self = self else { return }
                        switch event {
                        case .text(let t):
                            self.updateMessage(conversationID, messageID) { $0.text += t }
                        case .thinking(let t):
                            self.updateMessage(conversationID, messageID) { $0.thinking += t }
                        case .searching(let q):
                            self.updateMessage(conversationID, messageID) { m in
                                if !m.searchQueries.contains(q) { m.searchQueries.append(q) }
                            }
                        case .sources(let links):
                            self.updateMessage(conversationID, messageID) { m in
                                for link in links where !m.sources.contains(where: { $0.url == link.url }) {
                                    m.sources.append(link)
                                }
                            }
                        }
                    }
                } catch {
                    failure = error
                }
                guard let self = self else { return }

                // Auto mode: if the first model failed before writing anything, quietly try the other one.
                let wroteNothing = self.message(conversationID, messageID)?.text.isEmpty ?? true
                if failure != nil, !Task.isCancelled, wroteNothing, !queue.isEmpty {
                    let (next, nextLabel) = queue.removeFirst()
                    request = next
                    self.updateMessage(conversationID, messageID) { m in
                        m.thinking = ""
                        m.modelName = nextLabel
                    }
                    continue
                }
                break
            }

            guard let self = self else { return }
            self.finishStreaming(conversationID: conversationID, messageID: messageID, error: failure)
            if generateTitle && failure == nil {
                self.makeTitle(conversationID: conversationID, request: request)
            }
            let incognito = self.conversations.first(where: { $0.id == conversationID })?.isIncognito ?? false
            if failure == nil && settings.memoryEnabled && !incognito {
                self.updateMemories(conversationID: conversationID, replyID: messageID, request: request)
            }
            if failure == nil && !incognito {
                self.updateBrief(conversationID: conversationID, request: request)
            }
        }
    }

    func message(_ convID: UUID, _ msgID: UUID) -> ChatMessage? {
        guard let i = index(of: convID) else { return nil }
        return conversations[i].messages.first { $0.id == msgID }
    }

    func updateMessage(_ convID: UUID, _ msgID: UUID, _ change: (inout ChatMessage) -> Void) {
        guard let i = index(of: convID),
              let mi = conversations[i].messages.firstIndex(where: { $0.id == msgID }) else { return }
        change(&conversations[i].messages[mi])
    }

    func finishStreaming(conversationID: UUID, messageID: UUID, error: Error?) {
        if let loc = locate(messageID) {
            let text = conversations[loc.conv].messages[loc.msg].text
            let failed = error != nil
            Task { @MainActor in LiveActivityManager.shared.replyFinished(text: text, failed: failed) }
        }
        var cancelled = false
        if let error = error {
            if error is CancellationError { cancelled = true }
            if let urlError = error as? URLError, urlError.code == .cancelled { cancelled = true }
        }

        let playError = error != nil && !cancelled
        let playReply = error == nil
        Task { @MainActor in
            if playError { SoundFX.shared.play(.error) }
            else if playReply && UIApplication.shared.applicationState == .active { SoundFX.shared.play(.reply) }
        }
        if let error = error, !cancelled {
            let description = error.localizedDescription
            updateMessage(conversationID, messageID) { m in
                if m.text.isEmpty {
                    m.isError = true
                    m.text = description
                } else {
                    m.text += trf("\n\n> ⚠️ หยุดกลางคันเพราะเกิดข้อผิดพลาด: %@", description)
                }
            }
        }

        // Retry: keep earlier answers as variants (or restore the old one if the retry failed).
        if let previous = pendingVariants.removeValue(forKey: messageID), !previous.isEmpty,
           let i = index(of: conversationID) {
            if let mi = conversations[i].messages.firstIndex(where: { $0.id == messageID }) {
                let m = conversations[i].messages[mi]
                if m.isError || m.text.isEmpty {
                    conversations[i].messages[mi].isError = false
                    conversations[i].messages[mi].text = previous[previous.count - 1]
                    conversations[i].messages[mi].variants = previous
                    conversations[i].messages[mi].variantIndex = previous.count - 1
                } else {
                    let all = previous + [m.text]
                    conversations[i].messages[mi].variants = all
                    conversations[i].messages[mi].variantIndex = all.count - 1
                }
            }
        }

        // Drop an empty reply (e.g. the user tapped stop right away).
        if let i = index(of: conversationID),
           let mi = conversations[i].messages.firstIndex(where: { $0.id == messageID }),
           conversations[i].messages[mi].text.isEmpty {
            conversations[i].messages.remove(at: mi)
        }

        if let i = index(of: conversationID) {
            conversations[i].updatedAt = Date()
        }
        isStreaming = false
        streamingMessageID = nil
        streamTask = nil
        save()

        if error == nil, settings_agentEnabled() || messageHasImageAction(messageID) {
            runAgentActions(conversationID: conversationID, messageID: messageID)
        }
    }

    // MARK: - Long chats (context compaction)

    /// Rough size of what a model can take in one go, in characters.
    static func contextBudget(_ provider: Provider) -> Int {
        switch provider {
        case .groq: return 24_000          // free tier: ~8k tokens per request
        case .gemini, .anthropic: return 320_000
        }
    }

    private static func cost(_ m: ChatMessage) -> Int {
        var c = m.text.count + 40
        c += m.images.count * 1_500
        for f in m.files { c += f.isText ? f.size : f.size / 4 }
        for r in m.actionResults.values { c += r.detail.count }
        return c
    }

    @Published private(set) var compactingID: UUID?

    /// Returns the request unchanged when it fits, otherwise with older messages replaced by a summary.
    @MainActor func fitContext(_ request: ChatRequest, conversationID: UUID, knowledgeCount: Int) async -> ChatRequest {
        let budget = Self.contextBudget(request.provider)
        let all = request.messages
        guard all.count > knowledgeCount + 2 else { return request }
        let total = all.reduce(request.system.count) { $0 + Self.cost($1) }
        guard total > budget else { return request }

        let prefix = Array(all.prefix(knowledgeCount))
        let body = Array(all.dropFirst(knowledgeCount))
        let prefixCost = prefix.reduce(0) { $0 + Self.cost($1) }
        let keepBudget = max(budget / 4, budget - request.system.count - prefixCost - budget / 5)

        // Keep as many recent messages as fit; always keep the latest user message.
        var keepFrom = body.count
        var used = 0
        for idx in stride(from: body.count - 1, through: 0, by: -1) {
            let c = Self.cost(body[idx])
            if used + c > keepBudget && keepFrom < body.count { break }
            used += c
            keepFrom = idx
        }
        // The kept part must start with a user message.
        while keepFrom < body.count && body[keepFrom].role != .user { keepFrom += 1 }
        if keepFrom >= body.count { keepFrom = body.lastIndex(where: { $0.role == .user }) ?? body.count - 1 }
        guard keepFrom > 0 else { return request }

        guard let ci = index(of: conversationID) else { return request }
        var oldSummary = ""
        var chunkStart = 0
        if let through = conversations[ci].summaryThroughID,
           let t = body.firstIndex(where: { $0.id == through }), t < keepFrom {
            oldSummary = conversations[ci].contextSummary
            chunkStart = t + 1
        }
        let chunk = Array(body[chunkStart..<keepFrom])

        var summary = oldSummary
        if !chunk.isEmpty {
            compactingID = conversationID
            summary = await summarize(old: oldSummary, chunk: chunk, using: request, budget: budget) ?? oldSummary
            compactingID = nil
            if let ci2 = index(of: conversationID), !summary.isEmpty {
                conversations[ci2].contextSummary = summary
                conversations[ci2].summaryThroughID = body[keepFrom - 1].id
                save()
            }
        }

        var out = request
        out.messages = prefix + Array(body[keepFrom...])
        if !summary.isEmpty {
            out.system += "\n\nSummary of the earlier part of this conversation (older messages were condensed to save space; treat it as things you already know, and don't mention the summary):\n" + summary
        }
        return out
    }

    @MainActor private func summarize(old: String, chunk: [ChatMessage], using base: ChatRequest, budget: Int) async -> String? {
        let room = Int(Double(budget) * 0.55) - old.count
        let perMessage = max(200, min(1_500, room / max(chunk.count, 1)))
        var transcript = ""
        for m in chunk {
            var t = ArtifactParser.stripArtifacts(m.text).trimmingCharacters(in: .whitespacesAndNewlines)
            if m.isHidden { t = "(tool results) " + t }
            if t.count > perMessage { t = String(t.prefix(perMessage)) + "…" }
            if !m.files.isEmpty { t += " [files: " + m.files.map { $0.displayName }.joined(separator: ", ") + "]" }
            if !m.images.isEmpty { t += " [\(m.images.count) image(s)]" }
            transcript += (m.role == .user ? "User: " : "Assistant: ") + t + "\n\n"
        }
        var req = base
        req.showThinking = false
        req.webSearch = false
        req.maxTokens = 2_000
        req.system = """
        You condense the earlier part of a chat so an AI assistant can continue it without the full history.
        Write a compact summary in the same language the user writes in. Keep: the user's goals and requests, \
        decisions made, important facts, names, numbers, code or file names, open questions, and anything the \
        assistant promised to do. Drop small talk. Use short bullet points, at most about 350 words.
        """
        req.messages = [ChatMessage(role: .user, text: """
        \(old.isEmpty ? "" : "Summary so far:\n\(old)\n\n")Messages to add to the summary:

        \(transcript)
        Write the updated summary now.
        """)]
        guard let raw = try? await AIService.complete(req) else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(6_000))
    }

    func makeTitle(conversationID: UUID, request: ChatRequest) {
        guard let i = index(of: conversationID),
              var firstUser = conversations[i].messages.first(where: { $0.role == .user }) else { return }
        if firstUser.text.isEmpty, let f = firstUser.files.first { firstUser.text = "(a file named \(f.displayName))" }
        var titleRequest = request
        titleRequest.showThinking = false
        titleRequest.webSearch = false
        titleRequest.maxTokens = 2000
        titleRequest.system = "You write very short chat titles. Reply with the title only: at most 6 words, same language as the user's message, no quotes, no trailing punctuation."
        let snippet = String(firstUser.text.prefix(1500))
        titleRequest.messages = [ChatMessage(role: .user, text: "Write a title for a chat that starts with this message:\n\n\(snippet.isEmpty ? "(an image)" : snippet)")]

        Task { @MainActor [weak self] in
            guard let raw = try? await AIService.complete(titleRequest) else { return }
            var title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            title = title.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”#*"))
            title = String(title.split(separator: "\n").first ?? "")
            guard !title.isEmpty, let self = self, let idx = self.index(of: conversationID) else { return }
            self.conversations[idx].title = String(title.prefix(60))
            self.save()
        }
    }

    /// Asks the model whether the latest exchange changes what we remember: add, correct or forget facts.
    private func updateMemories(conversationID: UUID, replyID: UUID, request: ChatRequest) {
        guard let i = index(of: conversationID),
              let ri = conversations[i].messages.firstIndex(where: { $0.id == replyID }),
              ri > 0 else { return }
        let reply = conversations[i].messages[ri]
        guard let userMessage = conversations[i].messages[..<ri].last(where: { $0.role == .user }),
              userMessage.text.count >= 6, !reply.isError else { return }
        let projectID = conversations[i].projectID
        let projectName = project(projectID)?.name

        let visible = memoryItems(for: projectID)
        let existing = visible.isEmpty ? "(empty)" : visible.enumerated().map { n, m in
            "\(n + 1). \(m.projectID == nil ? "" : "[project] ")\(m.text)"
        }.joined(separator: "\n")

        let projectLine = projectName.map {
            "ADD PROJECT: <fact>    a fact that only matters for the project \"\($0)\" (its goals, decisions, names, status)\n"
        } ?? ""
        var memoryRequest = request
        memoryRequest.showThinking = false
        memoryRequest.webSearch = false
        memoryRequest.maxTokens = 2000
        memoryRequest.system = """
        You maintain the long-term memory of a personal AI assistant.
        Read the latest exchange and decide if the memory must change. Remember lasting facts: the user's name, \
        job, location, preferences, goals, ongoing work, important personal details, and anything the user asks \
        you to remember. Ignore one-off requests, general knowledge and temporary details.
        Reply with one command per line, nothing else:
        ADD: <fact>            a new fact about the user (one short sentence, in the user's language)
        \(projectLine)UPDATE <n>: <fact>     memory <n> is outdated or wrong; replace it
        DELETE <n>             memory <n> is no longer true, or the user asked to forget it
        If nothing should change, reply exactly: NONE
        """
        memoryRequest.messages = [ChatMessage(role: .user, text: """
        Current memory:
        \(existing)

        Latest exchange:
        User: \(String(userMessage.text.prefix(2000)))
        Assistant: \(String(ArtifactParser.stripArtifacts(reply.text).prefix(1500)))
        """)]

        Task { @MainActor [weak self] in
            guard let raw = try? await AIService.complete(memoryRequest) else { return }
            guard let self = self else { return }
            let changed = self.applyMemoryCommands(raw, visible: visible, projectID: projectID)
            if changed {
                withAnimation(Theme.spring) { self.memoryToast = tr("อัปเดตความจำแล้ว") }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    withAnimation(Theme.spring) { self.memoryToast = nil }
                }
            }
        }
    }

    /// Returns true if anything changed.
    private func applyMemoryCommands(_ raw: String, visible: [MemoryItem], projectID: UUID?) -> Bool {
        var changed = false
        var deletes: [UUID] = []
        var adds = 0
        for rawLine in raw.components(separatedBy: "\n") {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("- ") || line.hasPrefix("* ") { line = String(line.dropFirst(2)) }
            let upper = line.uppercased()
            func rest(after p: Int) -> String {
                String(line.dropFirst(p)).trimmingCharacters(in: CharacterSet(charactersIn: " :")).trimmingCharacters(in: .whitespaces)
            }
            if upper.hasPrefix("ADD PROJECT:"), let pid = projectID {
                let t = rest(after: 12)
                if !t.isEmpty, t.count < 300, adds < 5 { addMemory(t, projectID: pid); adds += 1; changed = true }
            } else if upper.hasPrefix("ADD:") {
                let t = rest(after: 4)
                if !t.isEmpty, t.count < 300, adds < 5 { addMemory(t); adds += 1; changed = true }
            } else if upper.hasPrefix("UPDATE") {
                let body = rest(after: 6)
                let parts = body.split(separator: ":", maxSplits: 1)
                if parts.count == 2, let n = Int(parts[0].trimmingCharacters(in: .whitespaces)),
                   visible.indices.contains(n - 1) {
                    var item = visible[n - 1]
                    let t = parts[1].trimmingCharacters(in: .whitespaces)
                    if !t.isEmpty && t.count < 300 && t != item.text { item.text = t; updateMemory(item); changed = true }
                }
            } else if upper.hasPrefix("DELETE") {
                let digits = rest(after: 6).prefix { $0.isNumber }
                if let n = Int(digits), visible.indices.contains(n - 1) { deletes.append(visible[n - 1].id) }
            }
        }
        for id in deletes { deleteMemory(id); changed = true }
        return changed
    }

    /// Projects: keep a 1–2 sentence description of each chat so other chats in the project know about it.
    private func updateBrief(conversationID: UUID, request: ChatRequest) {
        guard let i = index(of: conversationID), conversations[i].projectID != nil else { return }
        let visible = conversations[i].messages.filter { !$0.isHidden && !$0.isError }
        let n = visible.count
        // Refresh at 2, 6, 12, 20, 30… messages.
        guard [2, 6, 12, 20].contains(n) || (n > 20 && n % 10 == 0) else { return }
        var transcript = ""
        for m in visible.suffix(14) {
            let t = ArtifactParser.stripArtifacts(m.text)
            transcript += (m.role == .user ? "User: " : "Assistant: ") + String(t.prefix(600)) + "\n"
        }
        var req = request
        req.showThinking = false
        req.webSearch = false
        req.maxTokens = 400
        req.system = "Describe what this chat is about and where it stands, in 1–2 short sentences, in the user's language. Reply with the description only."
        req.messages = [ChatMessage(role: .user, text: (conversations[i].brief.isEmpty ? "" : "Previous description: \(conversations[i].brief)\n\n") + transcript)]
        Task { @MainActor [weak self] in
            guard let raw = try? await AIService.complete(req), let self = self,
                  let idx = self.index(of: conversationID) else { return }
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            self.conversations[idx].brief = String(text.prefix(400))
            self.save()
        }
    }

    private static func fallbackTitle(from text: String) -> String {
        let firstLine = text.split(separator: "\n").first.map(String.init) ?? ""
        if firstLine.isEmpty { return tr("รูปภาพ") }
        return firstLine.count > 40 ? String(firstLine.prefix(40)) + "…" : firstLine
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([Conversation].self, from: data) else { return }
        conversations = decoded
    }

    private static func read<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: documents.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func write<T: Encodable>(_ value: T, to name: String) {
        let url = documents.appendingPathComponent(name)
        DispatchQueue.global(qos: .utility).async {
            if let data = try? JSONEncoder().encode(value) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    func saveProjects() { Self.write(projects, to: "projects.json") }
    func saveMemories() { Self.write(memories, to: "memory.json") }

    func save() {
        let snapshot = conversations.filter { !$0.isIncognito }
        let url = fileURL
        DispatchQueue.global(qos: .utility).async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}

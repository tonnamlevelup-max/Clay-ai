import Foundation
import SwiftUI
import UIKit
import UserNotifications

// MARK: - Model

struct CodeStep: Identifiable, Codable, Hashable {
    enum Kind: String, Codable { case user, assistant, tool, error, info }
    var id = UUID()
    var kind: Kind
    var text: String
    var detail: String = ""
    var icon: String = ""
    var ok: Bool = true
    var link: String? = nil
    var date = Date()
}

/// One line of the conversation sent to the model.
struct CodeTurn: Codable, Hashable {
    var role: String   // "user" | "assistant"
    var text: String
}

struct CodeSession: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var repo: String?               // "owner/name"
    var baseBranch: String = "main"
    var branch: String = "main"
    var directToBase = false
    var steps: [CodeStep] = []
    var turns: [CodeTurn] = []
    /// Edits not committed yet: path → new text, or nil = delete.
    var pending: [String: String?] = [:]
    var status: String = "idle"     // idle | running | waiting | failed
    var archived = false
    var prURL: String? = nil
    var lastCommit: String? = nil
    var created = Date()
    var updated = Date()
    /// Text of each edited file before the first edit (nil = new file), for the diff view.
    var originals: [String: String?] = [:]
    /// A pull-request review written by the agent, waiting for the user to post it.
    var review: CodeReviewDraft? = nil

    enum CodingKeys: String, CodingKey {
        case id, title, repo, baseBranch, branch, directToBase, steps, turns, pending, status, archived, prURL, lastCommit, created, updated, originals, review
    }

    var isRunning: Bool { status == "running" }
    var branchURL: String? {
        guard let repo else { return nil }
        return "https://github.com/\(repo)/tree/\(branch)"
    }
}

struct CodeReviewDraft: Codable, Hashable {
    var number: Int
    var title: String = ""
    var body: String
    var event: String = "COMMENT"   // COMMENT | APPROVE | REQUEST_CHANGES
}

extension CodeSession {
    /// Tolerant decoding so sessions saved by older versions still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(title: try c.decodeIfPresent(String.self, forKey: .title) ?? "Session")
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        repo = try c.decodeIfPresent(String.self, forKey: .repo)
        baseBranch = try c.decodeIfPresent(String.self, forKey: .baseBranch) ?? "main"
        branch = try c.decodeIfPresent(String.self, forKey: .branch) ?? "main"
        directToBase = try c.decodeIfPresent(Bool.self, forKey: .directToBase) ?? false
        steps = try c.decodeIfPresent([CodeStep].self, forKey: .steps) ?? []
        turns = try c.decodeIfPresent([CodeTurn].self, forKey: .turns) ?? []
        pending = try c.decodeIfPresent([String: String?].self, forKey: .pending) ?? [:]
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "idle"
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        prURL = try c.decodeIfPresent(String.self, forKey: .prURL)
        lastCommit = try c.decodeIfPresent(String.self, forKey: .lastCommit)
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date()
        updated = try c.decodeIfPresent(Date.self, forKey: .updated) ?? Date()
        originals = (try? c.decodeIfPresent([String: String?].self, forKey: .originals)) ?? [:]
        review = try? c.decodeIfPresent(CodeReviewDraft.self, forKey: .review)
    }
}

// MARK: - Store

@MainActor
final class CodeStore: ObservableObject {
    static let shared = CodeStore()

    @Published var sessions: [CodeSession] = []
    @Published var openID: UUID?
    /// What each running session is doing right now ("Reading Agent.swift…").
    @Published var phase: [UUID: String] = [:]
    @Published var queued: [UUID: [String]] = [:]

    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var runTokens: [UUID: UUID] = [:]
    private var saveWork: DispatchWorkItem?

    private var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("code_sessions.json")
    }

    init() {
        if let data = try? Data(contentsOf: fileURL),
           let list = try? JSONDecoder().decode([CodeSession].self, from: data) {
            // A session can't still be running after a relaunch.
            sessions = list.map { s in
                var s = s
                if s.status == "running" { s.status = "idle" }
                return s
            }
        }
    }

    var anyRunning: Bool { !tasks.isEmpty }
    var visible: [CodeSession] { sessions.filter { !$0.archived }.sorted { $0.updated > $1.updated } }
    var archivedSessions: [CodeSession] { sessions.filter { $0.archived }.sorted { $0.updated > $1.updated } }

    func session(_ id: UUID?) -> CodeSession? {
        guard let id else { return nil }
        return sessions.first { $0.id == id }
    }

    func update(_ id: UUID, _ change: (inout CodeSession) -> Void) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        change(&sessions[i])
        sessions[i].updated = Date()
        scheduleSave()
    }

    func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    func saveNow() {
        if let data = try? JSONEncoder().encode(sessions) { try? data.write(to: fileURL, options: .atomic) }
    }

    // MARK: Sessions

    func create(prompt: String, repo: GitHubRepo?, directToBase: Bool, settings: AppSettings) -> UUID {
        var s = CodeSession(title: Self.title(from: prompt))
        if let repo {
            s.repo = repo.fullName
            s.baseBranch = repo.defaultBranch
            s.directToBase = directToBase
            s.branch = directToBase ? repo.defaultBranch : "clay/" + Self.slug(prompt) + "-" + String(s.id.uuidString.prefix(4)).lowercased()
        }
        sessions.append(s)
        scheduleSave()
        send(s.id, text: prompt, settings: settings)
        return s.id
    }

    func send(_ id: UUID, text: String, settings: AppSettings) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if tasks[id] != nil {
            // Busy: the agent reads queued messages between steps.
            queued[id, default: []].append(t)
            update(id) { $0.steps.append(CodeStep(kind: .user, text: t, detail: "queued")) }
            return
        }
        update(id) {
            $0.steps.append(CodeStep(kind: .user, text: t))
            $0.turns.append(CodeTurn(role: "user", text: t))
            $0.status = "running"
        }
        requestNotificationPermission()
        let agent = CodeAgent(sessionID: id, settings: settings)
        let token = UUID()
        runTokens[id] = token
        tasks[id] = Task { [weak self] in
            await agent.run()
            guard let self, self.runTokens[id] == token else { return }
            self.tasks[id] = nil
            self.runTokens[id] = nil
            self.phase[id] = nil
            self.saveNow()
            // Messages that arrived after the last step start a new turn.
            let late = self.takeQueued(id)
            if !late.isEmpty, self.session(id)?.status != "failed" {
                self.update(id) { $0.turns.append(CodeTurn(role: "user", text: late.joined(separator: "\n"))) }
                self.resume(id, settings: settings)
            }
        }
    }

    /// Continues the agent without adding a new user step (used for queued messages).
    private func resume(_ id: UUID, settings: AppSettings) {
        update(id) { $0.status = "running" }
        let agent = CodeAgent(sessionID: id, settings: settings)
        let token = UUID()
        runTokens[id] = token
        tasks[id] = Task { [weak self] in
            await agent.run()
            guard let self, self.runTokens[id] == token else { return }
            self.tasks[id] = nil
            self.runTokens[id] = nil
            self.phase[id] = nil
            self.saveNow()
        }
    }

    func stop(_ id: UUID) {
        tasks[id]?.cancel()
        tasks[id] = nil
        runTokens[id] = nil
        phase[id] = nil
        queued[id] = nil
        update(id) {
            $0.status = "idle"
            $0.steps.append(CodeStep(kind: .info, text: tr("หยุดแล้ว")))
        }
    }

    func takeQueued(_ id: UUID) -> [String] {
        let q = queued[id] ?? []
        queued[id] = nil
        return q
    }

    func isRunning(_ id: UUID) -> Bool { tasks[id] != nil }

    func archive(_ id: UUID, _ value: Bool = true) {
        update(id) { $0.archived = value }
        if openID == id && value { openID = nil }
    }

    func delete(_ id: UUID) {
        stop(id)
        sessions.removeAll { $0.id == id }
        if openID == id { openID = nil }
        scheduleSave()
    }

    func rename(_ id: UUID, _ title: String) {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        update(id) { $0.title = t }
    }

    /// Point the session at another repository (a new work branch is made on the first commit).
    func switchRepo(_ id: UUID, to repo: GitHubRepo?) {
        guard tasks[id] == nil else { return }
        update(id) { s in
            s.repo = repo?.fullName
            s.baseBranch = repo?.defaultBranch ?? "main"
            s.directToBase = false
            s.branch = repo == nil ? "main" : "clay/" + Self.slug(s.title) + "-" + String(UUID().uuidString.prefix(4)).lowercased()
            s.pending = [:]
            s.originals = [:]
            s.prURL = nil
            s.lastCommit = nil
            s.review = nil
            s.steps.append(CodeStep(kind: .info, text: repo.map { trf("เปลี่ยนไปใช้ %@", $0.fullName) } ?? tr("ไม่ใช้ repository แล้ว")))
        }
    }

    func discardReview(_ id: UUID) {
        update(id) { $0.review = nil }
    }

    /// Posts the drafted review to GitHub; only runs when the user taps the button.
    func postReview(_ id: UUID) {
        guard let s = session(id), let repo = s.repo, let draft = s.review, tasks[id] == nil else { return }
        let token = GitHubAccount.shared.token
        tasks[id] = Task { [weak self] in
            guard let self else { return }
            self.phase[id] = tr("กำลังโพสต์รีวิว…")
            do {
                let url = try await GitHubAPI(token: token).postReview(repo, number: draft.number, body: draft.body, event: draft.event)
                self.update(id) {
                    $0.review = nil
                    $0.steps.append(CodeStep(kind: .tool, text: trf("โพสต์รีวิว PR #%@ แล้ว", draft.number), icon: "text.bubble",
                                             link: url.isEmpty ? "https://github.com/\(repo)/pull/\(draft.number)" : url))
                }
            } catch {
                self.update(id) { $0.steps.append(CodeStep(kind: .error, text: error.localizedDescription, ok: false)) }
            }
            self.tasks[id] = nil
            self.phase[id] = nil
        }
    }

    /// Commit leftover edits by hand (after a stop).
    func commitPending(_ id: UUID) {
        guard let s = session(id), let repo = s.repo, !s.pending.isEmpty, tasks[id] == nil else { return }
        let token = GitHubAccount.shared.token
        tasks[id] = Task { [weak self] in
            guard let self else { return }
            self.phase[id] = tr("กำลัง commit…")
            do {
                let api = GitHubAPI(token: token)
                if try await api.branchSHA(repo, s.branch) == nil {
                    guard let baseSHA = try await api.branchSHA(repo, s.baseBranch) else { throw GitHubError.message("No base branch") }
                    try await api.createBranch(repo, name: s.branch, from: baseSHA)
                }
                let sha = try await api.commit(repo, branch: s.branch, message: "Clay: " + s.title, changes: s.pending)
                self.update(id) {
                    $0.pending = [:]
                    $0.originals = [:]
                    $0.lastCommit = sha
                    $0.steps.append(CodeStep(kind: .tool, text: trf("Commit %@ ไปที่ %@", String(sha.prefix(7)), s.branch),
                                             icon: "checkmark.circle", link: "https://github.com/\(repo)/commit/\(sha)"))
                }
            } catch {
                self.update(id) { $0.steps.append(CodeStep(kind: .error, text: error.localizedDescription, ok: false)) }
            }
            self.tasks[id] = nil
            self.phase[id] = nil
        }
    }

    // MARK: Notifications

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func notifyFinished(_ id: UUID, text: String, failed: Bool) {
        if UIApplication.shared.applicationState == .active { SoundFX.shared.play(failed ? .error : .success) }
        guard UIApplication.shared.applicationState != .active, let s = session(id) else { return }
        let content = UNMutableNotificationContent()
        content.title = (failed ? "⚠️ " : "✅ ") + s.title
        let plain = text.replacingOccurrences(of: "\n", with: " ")
        content.body = plain.count > 180 ? String(plain.prefix(180)) + "…" : plain
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "code-\(id)", content: content, trigger: nil))
    }

    // MARK: Helpers

    static func title(from prompt: String) -> String {
        let one = prompt.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return one.count > 40 ? String(one.prefix(40)) + "…" : one
    }

    static func slug(_ s: String) -> String {
        let ascii = s.lowercased().unicodeScalars.map { CharacterSet.alphanumerics.contains($0) && $0.isASCII ? Character($0) : "-" }
        let joined = String(ascii).split(separator: "-").prefix(4).joined(separator: "-")
        return joined.isEmpty ? "task" : String(joined.prefix(30))
    }
}

// MARK: - Agent

/// Works on a GitHub repository the way Claude Code does: read, search, edit, commit, build, fix, open a PR.
@MainActor
final class CodeAgent {
    let sessionID: UUID
    let settings: AppSettings
    private var store: CodeStore { .shared }
    private let api: GitHubAPI

    // Per-run caches.
    private var tree: [GitHubAPI.TreeEntry]?
    private var fileCache: [String: String] = [:]
    private var branchExists: Bool?
    private let maxTurns = 40

    init(sessionID: UUID, settings: AppSettings) {
        self.sessionID = sessionID
        self.settings = settings
        self.api = GitHubAPI(token: GitHubAccount.shared.token)
    }

    private var session: CodeSession? { store.session(sessionID) }

    private func setPhase(_ text: String) { store.phase[sessionID] = text }

    private func addStep(_ step: CodeStep) { store.update(sessionID) { $0.steps.append(step) } }

    // MARK: Loop

    func run() async {
        var finalText = ""
        var failed = false
        for turn in 1...maxTurns {
            if Task.isCancelled { return }
            // Messages the user sent while we were working.
            let q = store.takeQueued(sessionID)
            if !q.isEmpty {
                store.update(sessionID) { s in
                    s.turns.append(CodeTurn(role: "user", text: "New message from the user while you were working:\n" + q.joined(separator: "\n")))
                }
            }
            setPhase(turn == 1 ? "Cogitating…" : ["Cogitating…", "Thinking…", "Working…", "Pondering…"][turn % 4])
            guard let raw = await askModel() else {
                failed = true
                finalText = tr("เรียก AI ไม่สำเร็จ ตรวจสอบ API key หรือโควตา แล้วส่งข้อความใหม่อีกครั้ง")
                addStep(CodeStep(kind: .error, text: finalText, ok: false))
                break
            }
            if Task.isCancelled { return }
            let reply = Self.parse(raw)
            store.update(sessionID) { $0.turns.append(CodeTurn(role: "assistant", text: Self.compactAssistant(raw))) }

            if !reply.thought.isEmpty && reply.calls.isEmpty == false {
                addStep(CodeStep(kind: .assistant, text: reply.thought))
            }

            if reply.calls.isEmpty {
                // A plain answer: the turn is over.
                finalText = reply.message ?? raw
                addStep(CodeStep(kind: .assistant, text: finalText))
                break
            }

            var results: [String] = []
            var stopForUser = false
            for call in reply.calls.prefix(6) {
                if Task.isCancelled { return }
                if call.tool == "ask_user" {
                    finalText = call.str("question") ?? call.str("text") ?? reply.message ?? ""
                    addStep(CodeStep(kind: .assistant, text: finalText))
                    stopForUser = true
                    break
                }
                if call.tool == "done" || call.tool == "reply" {
                    finalText = call.str("summary") ?? call.str("text") ?? reply.message ?? ""
                    addStep(CodeStep(kind: .assistant, text: finalText))
                    stopForUser = true
                    break
                }
                let result = await execute(call)
                results.append("[\(call.tool)] " + result)
            }
            if stopForUser { break }
            let joined = "Tool results:\n" + results.joined(separator: "\n\n")
            store.update(sessionID) { $0.turns.append(CodeTurn(role: "user", text: joined)) }
            if turn == maxTurns {
                finalText = tr("ทำครบจำนวนขั้นสูงสุดแล้ว ส่งข้อความ \"ทำต่อ\" เพื่อให้ทำต่อ")
                addStep(CodeStep(kind: .info, text: finalText))
            }
        }
        store.update(sessionID) { $0.status = failed ? "failed" : "idle" }
        store.notifyFinished(sessionID, text: finalText, failed: failed)
    }

    // MARK: Model

    private func models() -> [ModelOption] {
        var list: [ModelOption] = []
        let current = settings.currentModel
        if !current.isAuto && !current.isLocked { list.append(current) }
        if !settings.apiKey(for: .gemini).isEmpty { list.append(.hydrogen); list.append(.flashLite) }
        if !settings.apiKey(for: .groq).isEmpty { list.append(.gptOss120) }
        var seen = Set<String>()
        return list.filter { seen.insert($0.id).inserted }
    }

    private func askModel() async -> String? {
        guard let s = session else { return nil }
        for m in models() {
            let budget = m.provider == .groq ? 22_000 : 160_000
            let msgs = Self.fit(s.turns, budget: budget).map { ChatMessage(role: $0.role == "user" ? .user : .assistant, text: $0.text) }
            let req = ChatRequest(model: m.id, provider: m.provider, apiKey: settings.apiKey(for: m.provider),
                                  system: systemPrompt(s), messages: msgs, maxTokens: 8000, showThinking: false)
            do {
                let out = try await AIService.complete(req)
                if !out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return out }
            } catch {
                if Task.isCancelled { return nil }
                continue
            }
        }
        return nil
    }

    /// Keeps the newest turns whole and shortens old tool results until it fits.
    static func fit(_ turns: [CodeTurn], budget: Int) -> [CodeTurn] {
        var list = turns
        var total = list.reduce(0) { $0 + $1.text.count }
        var i = 0
        while total > budget && i < list.count - 4 {
            if list[i].role == "user" && list[i].text.hasPrefix("Tool results:") && list[i].text.count > 600 {
                total -= list[i].text.count - 600
                list[i].text = String(list[i].text.prefix(600)) + "\n…(older result shortened)"
            }
            i += 1
        }
        while total > budget && list.count > 3 {
            total -= list[0].text.count
            list.removeFirst()
        }
        // The conversation must start with the user.
        while let first = list.first, first.role != "user" { list.removeFirst() }
        return list
    }

    static func compactAssistant(_ raw: String) -> String {
        raw.count > 12_000 ? String(raw.prefix(12_000)) : raw
    }

    private func systemPrompt(_ s: CodeSession) -> String {
        let repoPart: String
        if let repo = s.repo {
            repoPart = """
            Repository: \(repo) (GitHub). Base branch: \(s.baseBranch). You commit to branch: \(s.branch)\(s.directToBase ? " (the base branch itself; the user chose to commit directly)" : " (a work branch; open a pull request at the end)").
            Uncommitted edits right now: \(s.pending.isEmpty ? "none" : s.pending.keys.sorted().joined(separator: ", ")).
            """
        } else {
            repoPart = "No repository is connected. You can still write code, run Python/JavaScript with run_code, and create files with write_file (the user downloads them)."
        }
        return """
        You are Clay Code, the coding agent inside Clay (an AI app made by Claycover'Teams). You work like Claude Code: you explore the code, make focused edits, verify, and report back. You run on the user's phone and reach the repository through the GitHub API; there is no shell.
        \(repoPart)

        Reply with ONE JSON object and nothing else:
        {"thought":"what you're doing, one short sentence in the user's language","actions":[{"tool":"read_file","path":"src/App.swift"}, …]}
        Results come back in the next message. When the work is finished (or you need nothing more), reply:
        {"thought":"…","actions":[{"tool":"done","summary":"Markdown summary for the user: what you changed, files, commit/PR links, what to do next"}]}

        Tools:
        - list_files {"path":"optional/folder"} — files in the repo (with sizes).
        - read_file {"path":"…","start":1,"end":400} — file text with line numbers (max 500 lines per call).
        - search {"query":"text","path":"optional/folder"} — case-insensitive search across text files; returns path:line: text.
        - edit_file {"path":"…","old":"exact existing text","new":"replacement","all":false} — replace text exactly (include enough lines so it's unique). Preferred for changes.
        - write_file {"path":"…","content":"full file text"} — create a file or replace it entirely.
        - delete_file {"path":"…"}
        - changes {} — list uncommitted edits.
        - commit {"message":"short imperative commit message"} — commit all edits in one commit and push.
        - run_workflow {"name":"optional workflow name"} — run the repo's GitHub Actions workflow on your branch (or follow the run your commit started), wait for it, and get the result with the important error lines. Use it to verify builds; fix errors and repeat (at most 3 attempts, then explain).
        - open_pr {"title":"…","body":"…"} — open a pull request from your branch to the base branch.
        - run_code {"language":"python|javascript","code":"…"} — run a snippet on the phone to test logic.
        - list_prs {} — open pull requests.
        - read_pr {"number":12} — a pull request's description, files and diff.
        - checkout_pr {"number":12} — work on that pull request's branch (your commits go into it).
        - review_pr {"number":12,"body":"Markdown review","event":"COMMENT|APPROVE|REQUEST_CHANGES"} — draft a review. The user sees it and decides whether to post it; you never post it yourself. Point to files and lines, explain bugs and risks, suggest fixes.
        - ask_user {"question":"…"} — ask when the request is unclear or a decision is the user's.
        - done {"summary":"…"}

        Rules:
        - Read the relevant files before editing. Keep edits minimal and consistent with the project's style. Never invent file contents you haven't read.
        - Use edit_file with text copied exactly from read_file output (without the line-number prefixes).
        - You may send several independent tool calls in one reply (max 6).
        - Commit when a coherent change is complete. Don't commit secrets.
        - If the user asks to build or fix a build, commit then run_workflow, read errors, fix, and repeat.
        - On a work branch, open a pull request at the end unless the user said not to.
        - To review a pull request: read_pr, read the files you need for context, then review_pr, then done.
        - The done summary is shown to the user: write it in the user's language, short and clear, with links.
        """
    }

    // MARK: Parsing

    struct Call {
        let tool: String
        let args: [String: Any]
        func str(_ k: String) -> String? {
            if let s = args[k] as? String { return s }
            if let n = args[k] as? NSNumber { return n.stringValue }
            return nil
        }
        func int(_ k: String) -> Int? {
            if let n = args[k] as? NSNumber { return n.intValue }
            if let s = args[k] as? String { return Int(s) }
            return nil
        }
        func bool(_ k: String) -> Bool { (args[k] as? Bool) ?? ((args[k] as? String)?.lowercased() == "true") }
    }

    struct Reply {
        var thought = ""
        var calls: [Call] = []
        var message: String?
    }

    static func parse(_ raw: String) -> Reply {
        var r = Reply()
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip ```json fences.
        if text.hasPrefix("```") {
            text = text.components(separatedBy: "\n").dropFirst().joined(separator: "\n")
            if let end = text.range(of: "```", options: .backwards) { text = String(text[..<end.lowerBound]) }
        }
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let data = String(text[start...end]).data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            r.message = raw
            return r
        }
        r.thought = obj["thought"] as? String ?? ""
        r.message = obj["reply"] as? String ?? obj["summary"] as? String
        var list: [[String: Any]] = obj["actions"] as? [[String: Any]] ?? []
        if list.isEmpty, obj["tool"] != nil { list = [obj] }
        r.calls = list.compactMap { a in
            guard let tool = (a["tool"] as? String ?? a["action"] as? String)?.lowercased() else { return nil }
            var args = a
            args["tool"] = nil
            return Call(tool: tool, args: args)
        }
        if r.calls.isEmpty && r.message == nil { r.message = r.thought.isEmpty ? raw : r.thought }
        return r
    }

    // MARK: Tools

    private func execute(_ c: Call) async -> String {
        do {
            switch c.tool {
            case "list_files": return try await listFiles(c)
            case "read_file": return try await readFile(c)
            case "search": return try await search(c)
            case "edit_file": return try await editFile(c)
            case "write_file": return writeFile(c)
            case "delete_file": return deleteFile(c)
            case "changes": return changes()
            case "commit": return try await commit(c)
            case "run_workflow": return try await runWorkflow(c)
            case "open_pr": return try await openPR(c)
            case "run_code": return await runCode(c)
            case "list_prs": return try await listPRs()
            case "read_pr": return try await readPR(c)
            case "checkout_pr": return try await checkoutPR(c)
            case "review_pr": return reviewPR(c)
            default:
                return "Unknown tool \"\(c.tool)\"."
            }
        } catch {
            if Task.isCancelled { return "Cancelled." }
            let msg = error.localizedDescription
            addStep(CodeStep(kind: .tool, text: "\(c.tool): " + msg, icon: "exclamationmark.triangle", ok: false))
            return "Error: " + msg
        }
    }

    private func requireRepo() throws -> String {
        guard let repo = session?.repo else { throw GitHubError.message("No repository connected to this session.") }
        guard !api.token.isEmpty else { throw GitHubError.message(tr("ยังไม่ได้เชื่อม GitHub")) }
        return repo
    }

    /// The ref to read from: our branch once it exists, otherwise the base.
    private func readRef() async throws -> String {
        guard let s = session, let repo = s.repo else { return "main" }
        if branchExists == nil { branchExists = try await api.branchSHA(repo, s.branch) != nil }
        return branchExists == true ? s.branch : s.baseBranch
    }

    private func loadTree() async throws -> [GitHubAPI.TreeEntry] {
        if let tree { return tree }
        let repo = try requireRepo()
        let ref = try await readRef()
        guard let sha = try await api.branchSHA(repo, ref) else { throw GitHubError.message("Branch \(ref) not found") }
        let t = try await api.tree(repo, sha: sha)
        tree = t
        return t
    }

    /// Current text of a file including uncommitted edits; nil if it doesn't exist.
    private func content(_ path: String) async throws -> String? {
        if let s = session, let p = s.pending[path] { return p }
        if let cached = fileCache[path] { return cached }
        let repo = try requireRepo()
        let text = try await api.fileText(repo, path: path, ref: try await readRef())
        if let text { fileCache[path] = text }
        return text
    }

    private static func cleanPath(_ p: String?) -> String {
        var s = (p ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasPrefix("/") || s.hasPrefix("./") { s = String(s.dropFirst(s.hasPrefix("./") ? 2 : 1)) }
        return s
    }

    private func allPaths() async throws -> [String] {
        var paths = Set((try await loadTree()).map(\.path))
        for (p, v) in session?.pending ?? [:] { if v == nil { paths.remove(p) } else { paths.insert(p) } }
        return paths.sorted()
    }

    private func listFiles(_ c: Call) async throws -> String {
        let prefix = Self.cleanPath(c.str("path"))
        setPhase(tr("กำลังดูไฟล์…"))
        let sizes = Dictionary((try await loadTree()).map { ($0.path, $0.size) }, uniquingKeysWith: { a, _ in a })
        let paths = try await allPaths().filter { prefix.isEmpty || $0.hasPrefix(prefix.hasSuffix("/") ? prefix : prefix + "/") || $0 == prefix }
        addStep(CodeStep(kind: .tool, text: prefix.isEmpty ? tr("ดูรายชื่อไฟล์") : trf("ดูไฟล์ใน %@", prefix), detail: "\(paths.count) files", icon: "folder"))
        if paths.isEmpty { return "No files under \"\(prefix)\"." }
        let shown = paths.prefix(400).map { p in "\(p)" + (sizes[p].map { " (\($0) B)" } ?? " (new)") }
        return "\(paths.count) files" + (paths.count > 400 ? " (first 400 shown; narrow with path)" : "") + ":\n" + shown.joined(separator: "\n")
    }

    private func readFile(_ c: Call) async throws -> String {
        let path = Self.cleanPath(c.str("path"))
        setPhase(trf("กำลังอ่าน %@…", (path as NSString).lastPathComponent))
        guard let text = try await content(path) else {
            addStep(CodeStep(kind: .tool, text: trf("อ่าน %@", path), detail: "not found", icon: "doc.text", ok: false))
            return "File not found: \(path)"
        }
        let lines = text.components(separatedBy: "\n")
        let start = max(1, c.int("start") ?? 1)
        let end = min(lines.count, c.int("end") ?? (start + 499), start + 499)
        guard start <= lines.count else { return "\(path) has only \(lines.count) lines." }
        let body = (start...max(start, end)).map { "\($0)\t\(lines[$0 - 1])" }.joined(separator: "\n")
        addStep(CodeStep(kind: .tool, text: trf("อ่าน %@", path), detail: "lines \(start)–\(end) of \(lines.count)", icon: "doc.text"))
        var out = "\(path) (lines \(start)-\(end) of \(lines.count)):\n" + body
        if out.count > 40_000 { out = String(out.prefix(40_000)) + "\n…(truncated; read a smaller range)" }
        return out
    }

    private static let textExtensions: Set<String> = ["swift", "kt", "kts", "java", "js", "jsx", "ts", "tsx", "py", "rb", "go", "rs", "c", "h", "cpp", "hpp", "m", "mm",
        "cs", "php", "html", "htm", "css", "scss", "json", "yml", "yaml", "xml", "md", "txt", "gradle", "properties", "toml", "ini", "cfg", "sh", "lua", "luau",
        "sql", "vue", "svelte", "dart", "plist", "pbxproj", "gitignore", "env", "csv"]

    private func search(_ c: Call) async throws -> String {
        let query = (c.str("query") ?? "").lowercased()
        guard !query.isEmpty else { return "Empty query." }
        let prefix = Self.cleanPath(c.str("path"))
        setPhase(trf("กำลังค้นหา \"%@\"…", query))
        let tree = try await loadTree()
        let candidates = tree.filter { e in
            let ext = (e.path as NSString).pathExtension.lowercased()
            let name = (e.path as NSString).lastPathComponent.lowercased()
            return (Self.textExtensions.contains(ext) || Self.textExtensions.contains(name.replacingOccurrences(of: ".", with: "")))
                && e.size < 300_000 && (prefix.isEmpty || e.path.hasPrefix(prefix))
        }.prefix(220).map(\.path)
        // Fetch what isn't cached yet, a few at a time.
        let missing = candidates.filter { fileCache[$0] == nil && session?.pending[$0] == nil }
        let repo = try requireRepo()
        let ref = try await readRef()
        let api = self.api
        var fetched: [String: String] = [:]
        var index = 0
        while index < missing.count {
            if Task.isCancelled { return "Cancelled." }
            let batch = Array(missing[index..<min(index + 8, missing.count)])
            index += 8
            await withTaskGroup(of: (String, String?).self) { group in
                for p in batch {
                    group.addTask { (p, try? await api.fileText(repo, path: p, ref: ref)) }
                }
                for await (p, text) in group { if let text { fetched[p] = text } }
            }
        }
        for (p, t) in fetched { fileCache[p] = t }
        var hits: [String] = []
        var files = Set<String>()
        for p in candidates {
            guard let text = (session?.pending[p] ?? nil) ?? fileCache[p] else { continue }
            for (i, line) in text.components(separatedBy: "\n").enumerated() where line.lowercased().contains(query) {
                hits.append("\(p):\(i + 1): \(line.trimmingCharacters(in: .whitespaces).prefix(200))")
                files.insert(p)
                if hits.count >= 80 { break }
            }
            if hits.count >= 80 { break }
        }
        addStep(CodeStep(kind: .tool, text: trf("ค้นหา \"%@\"", query), detail: "\(hits.count) matches in \(files.count) files", icon: "magnifyingglass"))
        return hits.isEmpty ? "No matches for \"\(query)\" in \(candidates.count) text files." : hits.joined(separator: "\n")
    }

    private func stage(_ path: String, _ text: String?) {
        let before = fileCache[path]
        store.update(sessionID) { s in
            if s.originals[path] == nil { s.originals[path] = .some(before) }
            s.pending[path] = .some(text)
        }
        if let text { fileCache[path] = text } else { fileCache[path] = nil }
    }

    private func editFile(_ c: Call) async throws -> String {
        let path = Self.cleanPath(c.str("path"))
        guard let old = c.str("old"), !old.isEmpty else { return "edit_file needs \"old\" text." }
        let new = c.str("new") ?? ""
        setPhase(trf("กำลังแก้ %@…", (path as NSString).lastPathComponent))
        guard let text = try await content(path) else { return "File not found: \(path). Use write_file to create it." }
        let count = text.components(separatedBy: old).count - 1
        if count == 0 {
            addStep(CodeStep(kind: .tool, text: trf("แก้ %@", path), detail: "old text not found", icon: "pencil", ok: false))
            return "The old text was not found in \(path). Read the file again and copy the text exactly (without line numbers)."
        }
        if count > 1 && !c.bool("all") {
            return "The old text appears \(count) times in \(path). Include more surrounding lines to make it unique, or set \"all\":true."
        }
        let updated = c.bool("all") ? text.replacingOccurrences(of: old, with: new) : Self.replaceFirst(text, old, new)
        stage(path, updated)
        let added = new.components(separatedBy: "\n").count, removed = old.components(separatedBy: "\n").count
        addStep(CodeStep(kind: .tool, text: trf("แก้ %@", path), detail: "+\(added) −\(removed)\n\n- " + String(old.prefix(800)) + "\n+ " + String(new.prefix(800)), icon: "pencil"))
        return "Edited \(path) (\(count > 1 ? "\(count) places" : "1 place")). Not committed yet."
    }

    static func replaceFirst(_ text: String, _ old: String, _ new: String) -> String {
        guard let r = text.range(of: old) else { return text }
        return text.replacingCharacters(in: r, with: new)
    }

    private func writeFile(_ c: Call) -> String {
        let path = Self.cleanPath(c.str("path"))
        guard !path.isEmpty else { return "write_file needs a path." }
        let content = c.str("content") ?? ""
        stage(path, content)
        addStep(CodeStep(kind: .tool, text: trf("เขียน %@", path), detail: "\(content.components(separatedBy: "\n").count) lines\n\n" + String(content.prefix(1500)), icon: "doc.badge.plus"))
        return "Wrote \(path) (\(content.count) chars). Not committed yet."
    }

    private func deleteFile(_ c: Call) -> String {
        let path = Self.cleanPath(c.str("path"))
        stage(path, nil)
        addStep(CodeStep(kind: .tool, text: trf("ลบ %@", path), icon: "trash"))
        return "Deleted \(path). Not committed yet."
    }

    private func changes() -> String {
        let p = session?.pending ?? [:]
        if p.isEmpty { return "No uncommitted edits." }
        return p.keys.sorted().map { (p[$0] ?? nil) == nil ? "deleted: \($0)" : "changed: \($0)" }.joined(separator: "\n")
    }

    private func commit(_ c: Call) async throws -> String {
        let repo = try requireRepo()
        guard let s = session else { return "No session." }
        if s.pending.isEmpty { return "Nothing to commit." }
        let message = c.str("message") ?? "Update via Clay"
        setPhase(tr("กำลัง commit…"))
        if branchExists != true, try await api.branchSHA(repo, s.branch) == nil {
            guard let baseSHA = try await api.branchSHA(repo, s.baseBranch) else { throw GitHubError.message("Base branch \(s.baseBranch) not found") }
            try await api.createBranch(repo, name: s.branch, from: baseSHA)
        }
        branchExists = true
        let sha = try await api.commit(repo, branch: s.branch, message: message, changes: s.pending)
        let files = s.pending.count
        store.update(sessionID) {
            $0.pending = [:]
            $0.originals = [:]
            $0.lastCommit = sha
        }
        tree = nil
        addStep(CodeStep(kind: .tool, text: trf("Commit: %@", message), detail: "\(files) files → \(s.branch) (\(sha.prefix(7)))",
                         icon: "checkmark.circle", link: "https://github.com/\(repo)/commit/\(sha)"))
        return "Committed \(files) files to \(s.branch) as \(sha.prefix(7)): https://github.com/\(repo)/commit/\(sha)"
    }

    private func runWorkflow(_ c: Call) async throws -> String {
        let repo = try requireRepo()
        guard let s = session else { return "No session." }
        if !s.pending.isEmpty { return "There are uncommitted edits. Commit first, then run the workflow." }
        setPhase(tr("กำลังเริ่ม build…"))
        let flows = try await api.workflows(repo)
        guard !flows.isEmpty else { return "This repository has no GitHub Actions workflows." }
        let wanted = (c.str("name") ?? "").lowercased()
        let flow = flows.first { !wanted.isEmpty && ($0.name.lowercased().contains(wanted) || $0.path.lowercased().contains(wanted)) } ?? flows[0]

        // A push may already have started a run for our latest commit; follow it instead of starting another.
        let started = Date()
        var runID: Int?
        if let sha = s.lastCommit {
            for _ in 0..<3 {
                if let r = try await api.runs(repo, workflowID: flow.id, branch: s.branch).first(where: { $0.headSHA == sha }) { runID = r.id; break }
                try await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
        if runID == nil {
            try await api.dispatch(repo, workflowID: flow.id, ref: s.branch)
            for _ in 0..<12 {
                try await Task.sleep(nanoseconds: 5_000_000_000)
                let iso = ISO8601DateFormatter()
                if let r = try await api.runs(repo, workflowID: flow.id, branch: s.branch).first(where: {
                    (iso.date(from: $0.created) ?? .distantPast) > started.addingTimeInterval(-30)
                }) { runID = r.id; break }
            }
        }
        guard let id = runID else { return "The workflow \"\(flow.name)\" didn't start. It may not have a workflow_dispatch trigger." }
        addStep(CodeStep(kind: .tool, text: trf("เริ่ม build: %@", flow.name), icon: "hammer", link: "https://github.com/\(repo)/actions/runs/\(id)"))

        // Wait (up to 30 minutes).
        var run = try await api.run(repo, id: id)
        let begin = Date()
        while run.status != "completed" && Date().timeIntervalSince(begin) < 1800 {
            if Task.isCancelled { return "Cancelled." }
            let mins = Int(Date().timeIntervalSince(begin)) / 60, secs = Int(Date().timeIntervalSince(begin)) % 60
            setPhase(trf("กำลัง build… %@", String(format: "%d:%02d", mins, secs)))
            try await Task.sleep(nanoseconds: 10_000_000_000)
            run = try await api.run(repo, id: id)
        }
        if run.status != "completed" { return "The run is still going after 30 minutes: \(run.url)" }
        if run.conclusion == "success" {
            addStep(CodeStep(kind: .tool, text: tr("Build ผ่าน ✅"), icon: "checkmark.seal", link: run.url))
            return "Workflow \"\(flow.name)\" succeeded: \(run.url)"
        }
        setPhase(tr("กำลังอ่าน log…"))
        let log = try await api.failureLog(repo, runID: id)
        addStep(CodeStep(kind: .tool, text: trf("Build ไม่ผ่าน (%@)", run.conclusion), detail: log.prefix(4000).description,
                         icon: "xmark.octagon", ok: false, link: run.url))
        return "Workflow \"\(flow.name)\" finished: \(run.conclusion). \(run.url)\n\(log)"
    }

    private func openPR(_ c: Call) async throws -> String {
        let repo = try requireRepo()
        guard let s = session else { return "No session." }
        if s.branch == s.baseBranch { return "You're committing directly to \(s.baseBranch); no pull request needed." }
        if let url = s.prURL { return "A pull request already exists: \(url)" }
        if !s.pending.isEmpty { return "Commit your edits first." }
        setPhase(tr("กำลังเปิด Pull Request…"))
        let url = try await api.openPR(repo, head: s.branch, base: s.baseBranch, title: c.str("title") ?? s.title,
                                       body: (c.str("body") ?? "") + "\n\n— Made with Clay Code")
        store.update(sessionID) { $0.prURL = url }
        addStep(CodeStep(kind: .tool, text: tr("เปิด Pull Request แล้ว"), icon: "arrow.triangle.pull", link: url))
        return "Opened pull request: \(url)"
    }

    private func listPRs() async throws -> String {
        let repo = try requireRepo()
        setPhase(tr("กำลังดู Pull Requests…"))
        let list = try await api.pulls(repo)
        addStep(CodeStep(kind: .tool, text: tr("ดู Pull Requests"), detail: "\(list.count) open", icon: "arrow.triangle.pull"))
        if list.isEmpty { return "No open pull requests." }
        return list.map { "#\($0.number) \($0.title) (\($0.head) → \($0.base)) by \($0.author)" }.joined(separator: "\n")
    }

    private func readPR(_ c: Call) async throws -> String {
        let repo = try requireRepo()
        guard let n = c.int("number") else { return "read_pr needs a number." }
        setPhase(trf("กำลังอ่าน PR #%@…", n))
        let pr = try await api.pull(repo, number: n)
        var diff = try await api.pullDiff(repo, number: n)
        let size = diff.count
        if diff.count > 60_000 { diff = String(diff.prefix(60_000)) + "\n…(diff truncated; read files directly for the rest)" }
        addStep(CodeStep(kind: .tool, text: trf("อ่าน PR #%@", n), detail: pr.title + "\n\(size) chars of diff", icon: "arrow.triangle.pull",
                         link: pr.url))
        return "PR #\(n): \(pr.title)\nBy \(pr.author). \(pr.head) → \(pr.base). State: \(pr.state)\n\n\(pr.body.prefix(4000))\n\nDiff:\n\(diff)"
    }

    private func checkoutPR(_ c: Call) async throws -> String {
        let repo = try requireRepo()
        guard let n = c.int("number") else { return "checkout_pr needs a number." }
        guard let s = session else { return "No session." }
        if !s.pending.isEmpty { return "Commit or discard the current edits first." }
        let pr = try await api.pull(repo, number: n)
        store.update(sessionID) {
            $0.branch = pr.head
            $0.baseBranch = pr.base
            $0.directToBase = false
            $0.prURL = pr.url
        }
        branchExists = true
        tree = nil
        fileCache = [:]
        addStep(CodeStep(kind: .tool, text: trf("ทำงานบน PR #%@", n), detail: pr.head, icon: "arrow.triangle.branch", link: pr.url))
        return "Now working on branch \(pr.head) of PR #\(n). Commits go into the pull request."
    }

    private func reviewPR(_ c: Call) -> String {
        guard let n = c.int("number") else { return "review_pr needs a number." }
        let body = (c.str("body") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return "review_pr needs a body." }
        var event = (c.str("event") ?? "COMMENT").uppercased()
        if !["COMMENT", "APPROVE", "REQUEST_CHANGES"].contains(event) { event = "COMMENT" }
        store.update(sessionID) { $0.review = CodeReviewDraft(number: n, body: body, event: event) }
        addStep(CodeStep(kind: .tool, text: trf("ร่างรีวิว PR #%@", n), icon: "text.bubble"))
        return "Review drafted. The user will read it and decide whether to post it on GitHub."
    }

    private func runCode(_ c: Call) async -> String {
        let lang = CodeLanguage(tag: c.str("language") ?? "python") ?? .python
        let code = c.str("code") ?? ""
        setPhase(trf("กำลังรัน %@…", lang.label))
        let r = await CodeRunner.shared.run(code, language: lang)
        addStep(CodeStep(kind: .tool, text: trf("รัน %@", lang.label), detail: r.report.prefix(3000).description, icon: "play", ok: r.error == nil))
        return r.report
    }
}

import Foundation

/// GitHub REST API client for Clay Code. Uses a personal access token kept in the Keychain.
@MainActor
final class GitHubAccount: ObservableObject {
    static let shared = GitHubAccount()

    @Published private(set) var login: String = UserDefaults.standard.string(forKey: "github.login") ?? ""
    @Published private(set) var avatarURL: String = UserDefaults.standard.string(forKey: "github.avatar") ?? ""
    @Published private(set) var repos: [GitHubRepo] = []
    @Published private(set) var loadingRepos = false

    var token: String { Keychain.get("githubToken") }
    var isConnected: Bool { !token.isEmpty && !login.isEmpty }

    /// Checks the token, then saves it.
    func connect(token: String) async throws {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw GitHubError.message(tr("ใส่ token ก่อน")) }
        let user = try await GitHubAPI(token: t).json("GET", "/user") as? [String: Any]
        guard let name = user?["login"] as? String else { throw GitHubError.message(tr("token ใช้ไม่ได้")) }
        Keychain.set(t, for: "githubToken")
        login = name
        avatarURL = user?["avatar_url"] as? String ?? ""
        UserDefaults.standard.set(login, forKey: "github.login")
        UserDefaults.standard.set(avatarURL, forKey: "github.avatar")
        await loadRepos()
    }

    func disconnect() {
        Keychain.set("", for: "githubToken")
        login = ""
        avatarURL = ""
        repos = []
        UserDefaults.standard.removeObject(forKey: "github.login")
        UserDefaults.standard.removeObject(forKey: "github.avatar")
    }

    func loadRepos() async {
        guard !token.isEmpty else { return }
        loadingRepos = true
        defer { loadingRepos = false }
        var all: [GitHubRepo] = []
        for page in 1...4 {
            guard let list = try? await api.json("GET", "/user/repos?per_page=100&sort=pushed&page=\(page)") as? [[String: Any]] else { break }
            all += list.compactMap(GitHubRepo.init(json:))
            if list.count < 100 { break }
        }
        if !all.isEmpty { repos = all }
    }

    var api: GitHubAPI { GitHubAPI(token: token) }
}

struct GitHubRepo: Identifiable, Hashable, Codable {
    var fullName: String
    var defaultBranch: String
    var isPrivate: Bool
    var id: String { fullName }

    init(fullName: String, defaultBranch: String, isPrivate: Bool) {
        self.fullName = fullName
        self.defaultBranch = defaultBranch
        self.isPrivate = isPrivate
    }

    init?(json: [String: Any]) {
        guard let name = json["full_name"] as? String else { return nil }
        fullName = name
        defaultBranch = json["default_branch"] as? String ?? "main"
        isPrivate = json["private"] as? Bool ?? false
    }
}

enum GitHubError: LocalizedError {
    case http(Int, String)
    case message(String)

    var errorDescription: String? {
        switch self {
        case .http(let code, let msg):
            if code == 401 { return tr("GitHub token ใช้ไม่ได้หรือหมดอายุ (401)") }
            if code == 403 { return "GitHub 403: " + msg + "\n" + tr("token อาจไม่มีสิทธิ์นี้ (ต้องการ Contents, Pull requests, Actions และ Workflows แบบ Read and write)") }
            if code == 404 { return "GitHub 404: " + msg }
            return "GitHub \(code): \(msg)"
        case .message(let m): return m
        }
    }
}

struct GitHubAPI {
    let token: String
    static let base = "https://api.github.com"

    func request(_ method: String, _ path: String, body: Any? = nil, accept: String = "application/vnd.github+json") async throws -> (Data, HTTPURLResponse) {
        guard let url = URL(string: path.hasPrefix("http") ? path : Self.base + path) else { throw GitHubError.message("Bad URL: \(path)") }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 60
        req.setValue(accept, forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue("Clay-iOS", forHTTPHeaderField: "User-Agent")
        if !token.isEmpty { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw GitHubError.message("No response") }
        guard (200..<300).contains(http.statusCode) else {
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let msg = obj?["message"] as? String ?? String(data: data, encoding: .utf8)?.prefix(300).description ?? ""
            throw GitHubError.http(http.statusCode, msg)
        }
        return (data, http)
    }

    func json(_ method: String, _ path: String, body: Any? = nil) async throws -> Any? {
        let (data, _) = try await request(method, path, body: body)
        if data.isEmpty { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    // MARK: Git data

    func branchSHA(_ repo: String, _ branch: String) async throws -> String? {
        do {
            let ref = try await json("GET", "/repos/\(repo)/git/ref/heads/\(Self.escape(branch))") as? [String: Any]
            return (ref?["object"] as? [String: Any])?["sha"] as? String
        } catch GitHubError.http(404, _) {
            return nil
        }
    }

    func createBranch(_ repo: String, name: String, from sha: String) async throws {
        _ = try await json("POST", "/repos/\(repo)/git/refs", body: ["ref": "refs/heads/\(name)", "sha": sha])
    }

    struct TreeEntry { let path: String; let size: Int }

    func tree(_ repo: String, sha: String) async throws -> [TreeEntry] {
        let obj = try await json("GET", "/repos/\(repo)/git/trees/\(sha)?recursive=1") as? [String: Any]
        let items = obj?["tree"] as? [[String: Any]] ?? []
        return items.compactMap { item in
            guard item["type"] as? String == "blob", let path = item["path"] as? String else { return nil }
            return TreeEntry(path: path, size: item["size"] as? Int ?? 0)
        }
    }

    /// Raw file text at a ref; nil when the file doesn't exist.
    func fileText(_ repo: String, path: String, ref: String) async throws -> String? {
        do {
            let (data, _) = try await request("GET", "/repos/\(repo)/contents/\(Self.escapePath(path))?ref=\(Self.escape(ref))",
                                              accept: "application/vnd.github.raw")
            return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        } catch GitHubError.http(404, _) {
            return nil
        }
    }

    /// One commit with every change: path → new text, or nil to delete.
    func commit(_ repo: String, branch: String, message: String, changes: [String: String?]) async throws -> String {
        guard let head = try await branchSHA(repo, branch) else { throw GitHubError.message("Branch \(branch) not found") }
        let commitObj = try await json("GET", "/repos/\(repo)/git/commits/\(head)") as? [String: Any]
        guard let baseTree = (commitObj?["tree"] as? [String: Any])?["sha"] as? String else { throw GitHubError.message("No base tree") }
        var entries: [[String: Any]] = []
        for (path, content) in changes.sorted(by: { $0.key < $1.key }) {
            if let content {
                entries.append(["path": path, "mode": "100644", "type": "blob", "content": content])
            } else {
                entries.append(["path": path, "mode": "100644", "type": "blob", "sha": NSNull()])
            }
        }
        let tree = try await json("POST", "/repos/\(repo)/git/trees", body: ["base_tree": baseTree, "tree": entries]) as? [String: Any]
        guard let treeSHA = tree?["sha"] as? String else { throw GitHubError.message("Tree failed") }
        let newCommit = try await json("POST", "/repos/\(repo)/git/commits",
                                       body: ["message": message, "tree": treeSHA, "parents": [head]]) as? [String: Any]
        guard let sha = newCommit?["sha"] as? String else { throw GitHubError.message("Commit failed") }
        _ = try await json("PATCH", "/repos/\(repo)/git/refs/heads/\(Self.escape(branch))", body: ["sha": sha])
        return sha
    }

    func openPR(_ repo: String, head: String, base: String, title: String, body: String) async throws -> String {
        let pr = try await json("POST", "/repos/\(repo)/pulls", body: ["title": title, "head": head, "base": base, "body": body]) as? [String: Any]
        return pr?["html_url"] as? String ?? ""
    }

    // MARK: Pull requests

    struct PullInfo { let number: Int; let title: String; let body: String; let head: String; let base: String; let author: String; let state: String; let url: String }

    private static func pullInfo(_ o: [String: Any]) -> PullInfo {
        PullInfo(number: o["number"] as? Int ?? 0,
                 title: o["title"] as? String ?? "",
                 body: o["body"] as? String ?? "",
                 head: (o["head"] as? [String: Any])?["ref"] as? String ?? "",
                 base: (o["base"] as? [String: Any])?["ref"] as? String ?? "",
                 author: (o["user"] as? [String: Any])?["login"] as? String ?? "",
                 state: o["state"] as? String ?? "",
                 url: o["html_url"] as? String ?? "")
    }

    func pulls(_ repo: String) async throws -> [PullInfo] {
        let list = try await json("GET", "/repos/\(repo)/pulls?state=open&per_page=30") as? [[String: Any]] ?? []
        return list.map(Self.pullInfo)
    }

    func pull(_ repo: String, number: Int) async throws -> PullInfo {
        guard let o = try await json("GET", "/repos/\(repo)/pulls/\(number)") as? [String: Any] else {
            throw GitHubError.message("Pull request #\(number) not found")
        }
        return Self.pullInfo(o)
    }

    func pullDiff(_ repo: String, number: Int) async throws -> String {
        let (data, _) = try await request("GET", "/repos/\(repo)/pulls/\(number)", accept: "application/vnd.github.v3.diff")
        return String(data: data, encoding: .utf8) ?? ""
    }

    /// Returns the review's URL.
    func postReview(_ repo: String, number: Int, body: String, event: String) async throws -> String {
        let r = try await json("POST", "/repos/\(repo)/pulls/\(number)/reviews", body: ["body": body, "event": event]) as? [String: Any]
        return r?["html_url"] as? String ?? ""
    }

    // MARK: Actions

    struct Workflow { let id: Int; let name: String; let path: String }

    func workflows(_ repo: String) async throws -> [Workflow] {
        let obj = try await json("GET", "/repos/\(repo)/actions/workflows?per_page=50") as? [String: Any]
        return (obj?["workflows"] as? [[String: Any]] ?? []).compactMap {
            guard let id = $0["id"] as? Int else { return nil }
            return Workflow(id: id, name: $0["name"] as? String ?? "", path: $0["path"] as? String ?? "")
        }
    }

    func dispatch(_ repo: String, workflowID: Int, ref: String) async throws {
        _ = try await json("POST", "/repos/\(repo)/actions/workflows/\(workflowID)/dispatches", body: ["ref": ref])
    }

    struct Run { let id: Int; let status: String; let conclusion: String; let url: String; let headSHA: String; let created: String }

    func runs(_ repo: String, workflowID: Int, branch: String) async throws -> [Run] {
        let obj = try await json("GET", "/repos/\(repo)/actions/workflows/\(workflowID)/runs?branch=\(Self.escape(branch))&per_page=5") as? [String: Any]
        return (obj?["workflow_runs"] as? [[String: Any]] ?? []).compactMap {
            guard let id = $0["id"] as? Int else { return nil }
            return Run(id: id, status: $0["status"] as? String ?? "", conclusion: $0["conclusion"] as? String ?? "",
                       url: $0["html_url"] as? String ?? "", headSHA: $0["head_sha"] as? String ?? "",
                       created: $0["created_at"] as? String ?? "")
        }
    }

    func run(_ repo: String, id: Int) async throws -> Run {
        let o = try await json("GET", "/repos/\(repo)/actions/runs/\(id)") as? [String: Any] ?? [:]
        return Run(id: id, status: o["status"] as? String ?? "", conclusion: o["conclusion"] as? String ?? "",
                   url: o["html_url"] as? String ?? "", headSHA: o["head_sha"] as? String ?? "", created: o["created_at"] as? String ?? "")
    }

    /// The log of every failed job, trimmed to the lines that matter.
    func failureLog(_ repo: String, runID: Int) async throws -> String {
        let obj = try await json("GET", "/repos/\(repo)/actions/runs/\(runID)/jobs") as? [String: Any]
        let jobs = obj?["jobs"] as? [[String: Any]] ?? []
        var out = ""
        for job in jobs where (job["conclusion"] as? String) == "failure" {
            guard let jobID = job["id"] as? Int else { continue }
            let name = job["name"] as? String ?? "job"
            let failedSteps = (job["steps"] as? [[String: Any]] ?? []).filter { ($0["conclusion"] as? String) == "failure" }.compactMap { $0["name"] as? String }
            out += "Job \"\(name)\" failed at step: \(failedSteps.joined(separator: ", "))\n"
            if let (data, _) = try? await request("GET", "/repos/\(repo)/actions/jobs/\(jobID)/logs", accept: "*/*"),
               let text = String(data: data, encoding: .utf8) {
                out += Self.importantLines(text) + "\n"
            }
        }
        return out.isEmpty ? "(no failed job logs found)" : out
    }

    /// Error lines with a little context, plus the end of the log.
    static func importantLines(_ log: String) -> String {
        let lines = log.components(separatedBy: "\n").map { line -> String in
            // Drop the timestamp GitHub puts at the start of every line.
            if line.count > 29, line.dropFirst(4).hasPrefix("-"), let space = line.firstIndex(of: " ") { return String(line[line.index(after: space)...]) }
            return line
        }
        let markers = ["error:", "error ", "e: ", "failed", "exception", "fatal", "cannot find", "undefined", "unresolved", "expected", "warning: unreachable"]
        var keep = IndexSet()
        for (i, l) in lines.enumerated() {
            let low = l.lowercased()
            if markers.contains(where: { low.contains($0) }) && !low.contains("--stacktrace") && !low.hasPrefix("\tat ") {
                keep.insert(integersIn: max(0, i - 2)...min(lines.count - 1, i + 2))
            }
        }
        var picked = keep.prefix(160).map { lines[$0] }.joined(separator: "\n")
        if picked.count > 9000 { picked = String(picked.prefix(9000)) + "\n…" }
        let tail = lines.suffix(25).joined(separator: "\n")
        return "Relevant lines:\n" + (picked.isEmpty ? "(none matched)" : picked) + "\n\nLast lines:\n" + tail
    }

    static func escape(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "?&#"))) ?? s
    }

    static func escapePath(_ s: String) -> String {
        s.split(separator: "/", omittingEmptySubsequences: false).map { escape(String($0)) }.joined(separator: "/")
    }
}

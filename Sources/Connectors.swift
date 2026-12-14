import AuthenticationServices
import CryptoKit
import Foundation
import SwiftUI
import UIKit

// MARK: - Model

/// A service Clay talks to over MCP (Model Context Protocol), like Claude's connectors.
struct Connector: Identifiable, Codable, Hashable {
    enum Auth: String, Codable { case none, token, oauth }

    var id: UUID = UUID()
    var name: String
    var icon: String            // SF Symbol
    var url: String
    var auth: Auth
    var enabled: Bool = true
    var askBeforeChanges: Bool = true
    var tools: [MCPTool] = []
    var lastError: String? = nil
    var presetID: String? = nil

    var isConnected: Bool { !tools.isEmpty }
    var keychainKey: String { "connector.\(id.uuidString)" }
}

struct MCPTool: Codable, Hashable {
    var name: String
    var description: String
    /// Parameter names; required ones end with "*".
    var params: [String]
    var readOnly: Bool
}

/// Ready-made connectors.
struct ConnectorPreset: Identifiable {
    let id: String
    let name: String
    let icon: String
    let url: String
    let auth: Connector.Auth
    let blurb: String
    let howTo: String
    var urlEditable = false

    static var all: [ConnectorPreset] {
        [
            ConnectorPreset(id: "notion", name: "Notion", icon: "doc.text", url: "https://mcp.notion.com/mcp", auth: .oauth,
                            blurb: tr("ค้นหา อ่าน และสร้างหน้าใน Notion"),
                            howTo: tr("กด \"เชื่อมต่อ\" แล้วล็อกอิน Notion ในหน้าที่เปิดขึ้น เลือก workspace แล้วกดอนุญาต")),
            ConnectorPreset(id: "linear", name: "Linear", icon: "checklist", url: "https://mcp.linear.app/mcp", auth: .oauth,
                            blurb: tr("ดูและสร้าง issue / โปรเจกต์ใน Linear"),
                            howTo: tr("กด \"เชื่อมต่อ\" แล้วล็อกอิน Linear ในหน้าที่เปิดขึ้น")),
            ConnectorPreset(id: "github", name: "GitHub", icon: "chevron.left.forwardslash.chevron.right", url: "https://api.githubcopilot.com/mcp/", auth: .token,
                            blurb: tr("ดู repo, issue, pull request และโค้ดใน GitHub"),
                            howTo: tr("ไปที่ github.com → Settings → Developer settings → Personal access tokens → สร้าง token (ให้สิทธิ์ repo) แล้ววางที่นี่")),
            ConnectorPreset(id: "homeassistant", name: "Home Assistant", icon: "house", url: "http://homeassistant.local:8123/api/mcp", auth: .token,
                            blurb: tr("สั่งไฟ แอร์ และอุปกรณ์ในบ้าน"),
                            howTo: tr("ใน Home Assistant: เพิ่ม integration \"Model Context Protocol Server\" → ไปที่โปรไฟล์ → Security → สร้าง Long-lived access token แล้ววางที่นี่ ใส่ URL ของ Home Assistant ให้ถูก (ใช้ได้เฉพาะ Wi-Fi บ้าน ถ้าไม่มี Nabu Casa)"),
                            urlEditable: true),
            ConnectorPreset(id: "zapier", name: "Zapier", icon: "bolt", url: "", auth: .none,
                            blurb: tr("เชื่อมแอปอื่นอีกหลายพันแอปผ่าน Zapier"),
                            howTo: tr("ไปที่ mcp.zapier.com → สร้าง MCP server เลือก action ที่ต้องการ → คัดลอก Server URL มาวางที่นี่"),
                            urlEditable: true),
        ]
    }
}

enum MCPError: LocalizedError {
    case needsSignIn
    case http(Int, String)
    case rpc(String)
    case badResponse
    case cancelled

    var errorDescription: String? {
        switch self {
        case .needsSignIn: return tr("ต้องเชื่อมต่อ (ล็อกอิน) ใหม่")
        case .http(let code, let msg): return "HTTP \(code)" + (msg.isEmpty ? "" : ": \(msg.prefix(200))")
        case .rpc(let msg): return msg
        case .badResponse: return tr("เซิร์ฟเวอร์ตอบกลับในรูปแบบที่อ่านไม่ได้")
        case .cancelled: return tr("ยกเลิกแล้ว")
        }
    }
}

// MARK: - Manager

@MainActor
final class ConnectorManager: NSObject, ObservableObject {
    static let shared = ConnectorManager()

    @Published private(set) var connectors: [Connector] = []
    @Published var busy: Set<UUID> = []

    private struct Session { var id: String?; var version: String }
    private var sessions: [UUID: Session] = [:]
    private var nextID = 1
    private var authSession: ASWebAuthenticationSession?

    static let protocolVersion = "2025-06-18"
    private let defaultsKey = "connectors.v1"

    private override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let saved = try? JSONDecoder().decode([Connector].self, from: data) {
            connectors = saved
        }
        Self.snapshot = active
    }

    private func save() {
        if let data = try? JSONEncoder().encode(connectors) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
        Self.snapshot = active
    }

    /// Connected services, readable from anywhere (the prompt is built off the main actor).
    nonisolated(unsafe) static var snapshot: [Connector] = []

    var active: [Connector] { connectors.filter { $0.enabled && $0.isConnected } }

    func connector(named name: String) -> Connector? {
        let n = name.lowercased().trimmingCharacters(in: .whitespaces)
        return active.first { $0.name.lowercased() == n } ?? active.first { $0.name.lowercased().contains(n) || n.contains($0.name.lowercased()) }
    }

    func update(_ c: Connector) {
        if let i = connectors.firstIndex(where: { $0.id == c.id }) { connectors[i] = c } else { connectors.append(c) }
        save()
    }

    func remove(_ c: Connector) {
        connectors.removeAll { $0.id == c.id }
        sessions[c.id] = nil
        Keychain.set("", for: c.keychainKey)
        save()
    }

    // MARK: Connect

    /// Signs in if needed, then loads the tool list.
    func connect(_ connector: Connector, token: String? = nil) async {
        var c = connector
        busy.insert(c.id)
        defer { busy.remove(c.id) }
        if let token = token { Keychain.set(token.trimmingCharacters(in: .whitespacesAndNewlines), for: c.keychainKey) }
        sessions[c.id] = nil
        do {
            if c.auth == .oauth && OAuthTokens.load(c.keychainKey) == nil {
                try await signIn(c)
            }
            c.tools = try await listTools(c)
            c.lastError = nil
        } catch {
            c.lastError = error.localizedDescription
        }
        update(c)
    }

    func disconnect(_ connector: Connector) {
        var c = connector
        c.tools = []
        c.lastError = nil
        sessions[c.id] = nil
        Keychain.set("", for: c.keychainKey)
        update(c)
    }

    // MARK: JSON-RPC over Streamable HTTP

    private func authorization(_ c: Connector) async throws -> String? {
        switch c.auth {
        case .none: return nil
        case .token:
            let t = Keychain.get(c.keychainKey)
            return t.isEmpty ? nil : "Bearer \(t)"
        case .oauth:
            guard var tokens = OAuthTokens.load(c.keychainKey) else { throw MCPError.needsSignIn }
            if tokens.isExpired {
                tokens = try await refresh(tokens)
                tokens.save(c.keychainKey)
            }
            return "Bearer \(tokens.accessToken)"
        }
    }

    private func post(_ c: Connector, body: [String: Any], session: Session?) async throws -> (HTTPURLResponse, Data) {
        guard let url = URL(string: c.url) else { throw MCPError.rpc(tr("URL ไม่ถูกต้อง")) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if let s = session {
            req.setValue(s.version, forHTTPHeaderField: "MCP-Protocol-Version")
            if let id = s.id { req.setValue(id, forHTTPHeaderField: "Mcp-Session-Id") }
        }
        if let auth = try await authorization(c) { req.setValue(auth, forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw MCPError.badResponse }
        return (http, data)
    }

    /// Picks the JSON-RPC reply out of a plain JSON body or an SSE stream.
    private func decode(_ data: Data, response: HTTPURLResponse, id: Int) throws -> [String: Any] {
        let type = (response.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        var candidates: [[String: Any]] = []
        if type.contains("event-stream") {
            let text = String(decoding: data, as: UTF8.self)
            var buffer = ""
            for line in text.components(separatedBy: "\n") {
                if line.hasPrefix("data:") {
                    buffer += line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                } else if line.trimmingCharacters(in: .whitespaces).isEmpty, !buffer.isEmpty {
                    if let obj = (try? JSONSerialization.jsonObject(with: Data(buffer.utf8))) as? [String: Any] { candidates.append(obj) }
                    buffer = ""
                }
            }
            if !buffer.isEmpty, let obj = (try? JSONSerialization.jsonObject(with: Data(buffer.utf8))) as? [String: Any] { candidates.append(obj) }
        } else if let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            candidates.append(obj)
        } else if let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] {
            candidates.append(contentsOf: list)
        }
        guard let reply = candidates.first(where: { ($0["id"] as? NSNumber)?.intValue == id }) ?? candidates.last else {
            throw MCPError.badResponse
        }
        if let err = reply["error"] as? [String: Any] {
            throw MCPError.rpc(err["message"] as? String ?? "error")
        }
        return reply["result"] as? [String: Any] ?? [:]
    }

    private func ensureSession(_ c: Connector) async throws -> Session {
        if let s = sessions[c.id] { return s }
        let id = nextID; nextID += 1
        let body: [String: Any] = [
            "jsonrpc": "2.0", "id": id, "method": "initialize",
            "params": [
                "protocolVersion": Self.protocolVersion,
                "capabilities": [String: Any](),
                "clientInfo": ["name": "Clay", "version": "8.1"],
            ] as [String: Any],
        ]
        let (http, data) = try await post(c, body: body, session: nil)
        if http.statusCode == 401 { throw MCPError.needsSignIn }
        guard (200..<300).contains(http.statusCode) else {
            throw MCPError.http(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        let result = try decode(data, response: http, id: id)
        let session = Session(id: http.value(forHTTPHeaderField: "Mcp-Session-Id"),
                              version: result["protocolVersion"] as? String ?? Self.protocolVersion)
        sessions[c.id] = session
        // Tell the server we're ready (a notification: no reply expected).
        _ = try? await post(c, body: ["jsonrpc": "2.0", "method": "notifications/initialized"], session: session)
        return session
    }

    private func rpc(_ c: Connector, method: String, params: [String: Any], retry: Bool = true) async throws -> [String: Any] {
        let session = try await ensureSession(c)
        let id = nextID; nextID += 1
        let (http, data) = try await post(c, body: ["jsonrpc": "2.0", "id": id, "method": method, "params": params], session: session)
        if http.statusCode == 404 && retry && session.id != nil {
            // The server forgot our session: start a new one.
            sessions[c.id] = nil
            return try await rpc(c, method: method, params: params, retry: false)
        }
        if http.statusCode == 401 {
            if retry, c.auth == .oauth, let tokens = OAuthTokens.load(c.keychainKey), tokens.refreshToken != nil {
                var expired = tokens
                expired.expiresAt = .distantPast
                expired.save(c.keychainKey)
                sessions[c.id] = nil
                return try await rpc(c, method: method, params: params, retry: false)
            }
            throw MCPError.needsSignIn
        }
        guard (200..<300).contains(http.statusCode) else {
            throw MCPError.http(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        return try decode(data, response: http, id: id)
    }

    func listTools(_ c: Connector) async throws -> [MCPTool] {
        var tools: [MCPTool] = []
        var cursor: String?
        repeat {
            var params: [String: Any] = [:]
            if let cursor = cursor { params["cursor"] = cursor }
            let result = try await rpc(c, method: "tools/list", params: params)
            for t in result["tools"] as? [[String: Any]] ?? [] {
                guard let name = t["name"] as? String else { continue }
                let schema = t["inputSchema"] as? [String: Any] ?? [:]
                let props = (schema["properties"] as? [String: Any])?.keys.sorted() ?? []
                let required = Set(schema["required"] as? [String] ?? [])
                let annotations = t["annotations"] as? [String: Any] ?? [:]
                tools.append(MCPTool(
                    name: name,
                    description: (t["description"] as? String ?? "").replacingOccurrences(of: "\n", with: " "),
                    params: props.map { required.contains($0) ? $0 + "*" : $0 },
                    readOnly: annotations["readOnlyHint"] as? Bool ?? false))
            }
            cursor = result["nextCursor"] as? String
        } while cursor != nil && tools.count < 300
        return tools
    }

    /// Runs a tool and returns its text output.
    func callTool(_ c: Connector, tool: String, arguments: [String: Any]) async throws -> (text: String, isError: Bool) {
        let result = try await rpc(c, method: "tools/call", params: ["name": tool, "arguments": arguments])
        var parts: [String] = []
        for item in result["content"] as? [[String: Any]] ?? [] {
            switch item["type"] as? String {
            case "text": parts.append(item["text"] as? String ?? "")
            case "resource":
                if let r = item["resource"] as? [String: Any] { parts.append(r["text"] as? String ?? (r["uri"] as? String ?? "")) }
            case "resource_link": parts.append("Link: \(item["uri"] as? String ?? "")")
            case "image": parts.append("[image]")
            default: break
            }
        }
        if parts.isEmpty, let structured = result["structuredContent"],
           let data = try? JSONSerialization.data(withJSONObject: structured),
           let text = String(data: data, encoding: .utf8) {
            parts.append(text)
        }
        return (parts.joined(separator: "\n"), result["isError"] as? Bool ?? false)
    }

    // MARK: OAuth (discovery, dynamic client registration, PKCE)

    private func getJSON(_ url: URL) async -> [String: Any]? {
        var req = URLRequest(url: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(Self.protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        guard let result = try? await URLSession.shared.data(for: req),
              (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (try? JSONSerialization.jsonObject(with: result.0)) as? [String: Any]
    }

    private func wellKnown(_ base: URL, _ name: String) -> [URL] {
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return [] }
        let path = comps.path == "/" ? "" : comps.path
        comps.query = nil
        var urls: [URL] = []
        comps.path = "/.well-known/\(name)\(path)"
        if let u = comps.url { urls.append(u) }
        comps.path = "/.well-known/\(name)"
        if let u = comps.url, !urls.contains(u) { urls.append(u) }
        return urls
    }

    private func signIn(_ c: Connector) async throws {
        guard let serverURL = URL(string: c.url) else { throw MCPError.rpc(tr("URL ไม่ถูกต้อง")) }

        // 1. Where's the authorization server? (401 header, then .well-known)
        var resourceMetadataURL: URL?
        var probe = URLRequest(url: serverURL)
        probe.httpMethod = "POST"
        probe.setValue("application/json", forHTTPHeaderField: "Content-Type")
        probe.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        probe.httpBody = Data(#"{"jsonrpc":"2.0","id":0,"method":"ping"}"#.utf8)
        if let result = try? await URLSession.shared.data(for: probe),
           let header = (result.1 as? HTTPURLResponse)?.value(forHTTPHeaderField: "WWW-Authenticate"),
           let range = header.range(of: #"resource_metadata="([^"]+)""#, options: .regularExpression) {
            let value = header[range].replacingOccurrences(of: "resource_metadata=", with: "").replacingOccurrences(of: "\"", with: "")
            resourceMetadataURL = URL(string: value)
        }
        var resource: [String: Any]?
        for url in [resourceMetadataURL].compactMap({ $0 }) + wellKnown(serverURL, "oauth-protected-resource") {
            if let r = await getJSON(url) { resource = r; break }
        }
        let issuer = (resource?["authorization_servers"] as? [String])?.first.flatMap({ URL(string: $0) })
            ?? URL(string: "\(serverURL.scheme ?? "https")://\(serverURL.host ?? "")")!

        var meta: [String: Any]?
        for url in wellKnown(issuer, "oauth-authorization-server") + wellKnown(issuer, "openid-configuration") {
            if let m = await getJSON(url) { meta = m; break }
        }
        guard let m = meta,
              let authEndpoint = (m["authorization_endpoint"] as? String).flatMap({ URL(string: $0) }),
              let tokenEndpoint = m["token_endpoint"] as? String else {
            throw MCPError.rpc(tr("หาวิธีล็อกอินของบริการนี้ไม่เจอ ลองใช้แบบ token แทน"))
        }

        // 2. Register Clay as a client (dynamic client registration).
        let redirect = "clay://oauth"
        guard let registration = (m["registration_endpoint"] as? String).flatMap({ URL(string: $0) }) else {
            throw MCPError.rpc(tr("บริการนี้ไม่รองรับการลงทะเบียนแอปอัตโนมัติ ลองใช้แบบ token แทน"))
        }
        var reg = URLRequest(url: registration)
        reg.httpMethod = "POST"
        reg.setValue("application/json", forHTTPHeaderField: "Content-Type")
        reg.httpBody = try JSONSerialization.data(withJSONObject: [
            "client_name": "Clay",
            "redirect_uris": [redirect],
            "grant_types": ["authorization_code", "refresh_token"],
            "response_types": ["code"],
            "token_endpoint_auth_method": "none",
        ] as [String: Any])
        let (regData, _) = try await URLSession.shared.data(for: reg)
        guard let client = (try? JSONSerialization.jsonObject(with: regData)) as? [String: Any],
              let clientID = client["client_id"] as? String else {
            throw MCPError.rpc(tr("ลงทะเบียนแอปกับบริการนี้ไม่สำเร็จ"))
        }
        let clientSecret = client["client_secret"] as? String

        // 3. Sign in in a browser sheet (PKCE).
        let verifier = Self.randomString(64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        let state = Self.randomString(24)
        var comps = URLComponents(url: authEndpoint, resolvingAgainstBaseURL: false)!
        var items = comps.queryItems ?? []
        items += [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "resource", value: c.url),
        ]
        if let scopes = resource?["scopes_supported"] as? [String], !scopes.isEmpty {
            items.append(URLQueryItem(name: "scope", value: scopes.joined(separator: " ")))
        }
        comps.queryItems = items
        guard let authURL = comps.url else { throw MCPError.badResponse }

        let callback: URL = try await withCheckedThrowingContinuation { cont in
            let session = ASWebAuthenticationSession(url: authURL, callbackURLScheme: "clay") { url, error in
                if let url = url { cont.resume(returning: url) } else { cont.resume(throwing: error ?? MCPError.cancelled) }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.authSession = session
            if !session.start() { cont.resume(throwing: MCPError.cancelled) }
        }
        authSession = nil
        let query = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard query.first(where: { $0.name == "state" })?.value == state,
              let code = query.first(where: { $0.name == "code" })?.value else {
            throw MCPError.rpc(query.first(where: { $0.name == "error_description" })?.value ?? tr("ล็อกอินไม่สำเร็จ"))
        }

        // 4. Code → tokens.
        var form = ["grant_type": "authorization_code", "code": code, "redirect_uri": redirect,
                    "client_id": clientID, "code_verifier": verifier, "resource": c.url]
        if let secret = clientSecret { form["client_secret"] = secret }
        var tokens = try await Self.tokenRequest(tokenEndpoint, form: form)
        tokens.clientID = clientID
        tokens.clientSecret = clientSecret
        tokens.tokenEndpoint = tokenEndpoint
        tokens.resource = c.url
        tokens.save(c.keychainKey)
    }

    private func refresh(_ old: OAuthTokens) async throws -> OAuthTokens {
        guard let refreshToken = old.refreshToken, let endpoint = old.tokenEndpoint, let clientID = old.clientID else {
            throw MCPError.needsSignIn
        }
        var form = ["grant_type": "refresh_token", "refresh_token": refreshToken, "client_id": clientID]
        if let r = old.resource { form["resource"] = r }
        if let secret = old.clientSecret { form["client_secret"] = secret }
        var fresh = try await Self.tokenRequest(endpoint, form: form)
        fresh.refreshToken = fresh.refreshToken ?? refreshToken
        fresh.clientID = clientID
        fresh.clientSecret = old.clientSecret
        fresh.tokenEndpoint = endpoint
        fresh.resource = old.resource
        return fresh
    }

    private static func tokenRequest(_ endpoint: String, form: [String: String]) async throws -> OAuthTokens {
        guard let url = URL(string: endpoint) else { throw MCPError.badResponse }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = form.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? value)"
        }.joined(separator: "&").data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let access = obj["access_token"] as? String else {
            if (response as? HTTPURLResponse)?.statusCode == 400 { throw MCPError.needsSignIn }
            throw MCPError.http((response as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: data, as: UTF8.self))
        }
        let expiresIn = (obj["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        return OAuthTokens(accessToken: access, refreshToken: obj["refresh_token"] as? String,
                           expiresAt: Date().addingTimeInterval(expiresIn - 60))
    }

    private static func randomString(_ length: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<length).map { _ in chars.randomElement()! })
    }
}

extension ConnectorManager: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap { $0.windows }
                .first { $0.isKeyWindow } ?? ASPresentationAnchor()
        }
    }
}

struct OAuthTokens: Codable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date
    var clientID: String?
    var clientSecret: String?
    var tokenEndpoint: String?
    var resource: String?

    var isExpired: Bool { Date() >= expiresAt }

    static func load(_ key: String) -> OAuthTokens? {
        let raw = Keychain.get(key)
        guard !raw.isEmpty, let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(OAuthTokens.self, from: data)
    }

    func save(_ key: String) {
        if let data = try? JSONEncoder().encode(self), let text = String(data: data, encoding: .utf8) {
            Keychain.set(text, for: key)
        }
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - Prompt

enum ConnectorPrompt {
    /// Lists connected services and their tools for the AI.
    static func instructions() -> String? {
        let list = ConnectorManager.snapshot
        guard !list.isEmpty else { return nil }
        var text = """
        Connectors: the user connected these services. Use a tool with
        <action type="mcp" server="SERVICE NAME" tool="tool_name">{"arg": "value"}</action>
        The body is the tool's arguments as JSON (parameters marked * are required). The app runs it and sends you the result in a follow-up message; then answer the user. Tools that change data may need the user to tap Allow first. Prefer a connector over the browser when one fits.
        """
        for c in list {
            text += "\n\n\(c.name):"
            for t in c.tools.prefix(80) {
                let desc = t.description.count > 140 ? String(t.description.prefix(140)) + "…" : t.description
                text += "\n- \(t.name)(\(t.params.joined(separator: ", ")))" + (desc.isEmpty ? "" : ": \(desc)")
            }
            if c.tools.count > 80 { text += "\n- …and \(c.tools.count - 80) more tools" }
        }
        return text
    }

    static func mentioned(in text: String) -> Bool {
        let t = text.lowercased()
        return ConnectorManager.snapshot.contains { t.contains($0.name.lowercased()) }
    }
}

// MARK: - Settings UI

struct ConnectorsView: View {
    @ObservedObject private var manager = ConnectorManager.shared
    @State private var adding: ConnectorPreset?
    @State private var addingCustom = false

    var body: some View {
        SettingsPage(title: "Connectors") {
            if !manager.connectors.isEmpty {
                Section {
                    ForEach(manager.connectors) { c in
                        NavigationLink {
                            ConnectorDetailView(connectorID: c.id)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: c.icon)
                                    .frame(width: 30, height: 30)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.accent.opacity(0.12)))
                                    .foregroundStyle(Theme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(c.name).font(.body.weight(.medium))
                                    Text(status(c))
                                        .font(.caption)
                                        .foregroundStyle(c.lastError != nil ? Color.orange : Theme.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if manager.busy.contains(c.id) { ProgressView().controlSize(.small) }
                            }
                        }
                    }
                } header: {
                    Text(tr("ที่เชื่อมต่อไว้"))
                }
            }

            Section {
                ForEach(ConnectorPreset.all) { p in
                    Button {
                        adding = p
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: p.icon)
                                .frame(width: 30, height: 30)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.composer))
                                .foregroundStyle(Theme.textPrimary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name).font(.body.weight(.medium)).foregroundStyle(Theme.textPrimary)
                                Text(p.blurb).font(.caption).foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            Image(systemName: "plus.circle").foregroundStyle(Theme.accent)
                        }
                    }
                }
                Button {
                    addingCustom = true
                } label: {
                    Label(tr("เพิ่มเซิร์ฟเวอร์ MCP เอง"), systemImage: "server.rack")
                }
            } header: {
                Text(tr("เพิ่มการเชื่อมต่อ"))
            } footer: {
                Text(tr("Connectors ให้ Clay ใช้งานบริการอื่นผ่านมาตรฐาน MCP แบบเดียวกับ Claude สั่งในแชตได้เลย เช่น \"หาโน้ตเรื่องทริปใน Notion\" ข้อมูลล็อกอินเก็บใน Keychain ของเครื่อง"))
            }
        }
        .sheet(item: $adding) { preset in
            AddConnectorView(preset: preset)
        }
        .sheet(isPresented: $addingCustom) {
            AddConnectorView(preset: nil)
        }
    }

    private func status(_ c: Connector) -> String {
        if let e = c.lastError { return e }
        if !c.enabled { return tr("ปิดอยู่") }
        return c.isConnected ? trf("เชื่อมต่อแล้ว · %@ เครื่องมือ", c.tools.count) : tr("ยังไม่ได้เชื่อมต่อ")
    }
}

struct AddConnectorView: View {
    let preset: ConnectorPreset?
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var manager = ConnectorManager.shared
    @State private var name = ""
    @State private var url = ""
    @State private var auth: Connector.Auth = .none
    @State private var token = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if let p = preset {
                    Section {
                        Text(p.howTo).font(.footnote).foregroundStyle(Theme.textSecondary)
                    }
                } else {
                    Section {
                        TextField(tr("ชื่อ เช่น My Server"), text: $name)
                        Picker(tr("การยืนยันตัวตน"), selection: $auth) {
                            Text(tr("ไม่มี")).tag(Connector.Auth.none)
                            Text("Token").tag(Connector.Auth.token)
                            Text(tr("ล็อกอิน (OAuth)")).tag(Connector.Auth.oauth)
                        }
                    }
                }
                if preset == nil || preset?.urlEditable == true {
                    Section {
                        TextField("https://…", text: $url)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } header: {
                        Text(tr("URL ของเซิร์ฟเวอร์"))
                    }
                }
                if auth == .token {
                    Section {
                        SecureField("Token", text: $token)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } header: {
                        Text("Token")
                    }
                }
                if let error = error {
                    Section {
                        Text(error).font(.footnote).foregroundStyle(.orange)
                    }
                }
                Section {
                    Button {
                        connect()
                    } label: {
                        HStack {
                            Spacer()
                            if working { ProgressView() } else { Text(tr("เชื่อมต่อ")).font(.body.weight(.semibold)) }
                            Spacer()
                        }
                    }
                    .disabled(working || !canConnect)
                }
            }
            .navigationTitle(preset?.name ?? tr("เซิร์ฟเวอร์ MCP"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("ยกเลิก")) { dismiss() }
                }
            }
            .onAppear {
                if let p = preset {
                    name = p.name
                    url = p.url
                    auth = p.auth
                }
            }
        }
    }

    private var canConnect: Bool {
        let u = url.trimmingCharacters(in: .whitespaces)
        guard u.hasPrefix("http"), URL(string: u) != nil else { return false }
        if preset == nil && name.trimmingCharacters(in: .whitespaces).isEmpty { return false }
        if auth == .token && token.trimmingCharacters(in: .whitespaces).isEmpty { return false }
        return true
    }

    private func connect() {
        working = true
        error = nil
        let connector = Connector(name: name.trimmingCharacters(in: .whitespaces),
                                  icon: preset?.icon ?? "server.rack",
                                  url: url.trimmingCharacters(in: .whitespaces),
                                  auth: auth, presetID: preset?.id)
        Task { @MainActor in
            await manager.connect(connector, token: auth == .token ? token : nil)
            working = false
            if let saved = manager.connectors.first(where: { $0.id == connector.id }), saved.isConnected {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dismiss()
            } else {
                error = manager.connectors.first(where: { $0.id == connector.id })?.lastError ?? tr("เชื่อมต่อไม่สำเร็จ")
                if let failed = manager.connectors.first(where: { $0.id == connector.id }) { manager.remove(failed) }
            }
        }
    }
}

struct ConnectorDetailView: View {
    let connectorID: UUID
    @ObservedObject private var manager = ConnectorManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var newToken = ""

    private var connector: Connector? { manager.connectors.first { $0.id == connectorID } }

    var body: some View {
        if let c = connector {
            SettingsPage(title: c.name) {
                Section {
                    Toggle(tr("เปิดใช้"), isOn: Binding(get: { c.enabled }, set: { var x = c; x.enabled = $0; manager.update(x) }))
                    Toggle(tr("ถามก่อนแก้ไขข้อมูล"), isOn: Binding(get: { c.askBeforeChanges }, set: { var x = c; x.askBeforeChanges = $0; manager.update(x) }))
                    Text(c.url).font(.footnote).foregroundStyle(Theme.textSecondary).textSelection(.enabled)
                    if let e = c.lastError { Text(e).font(.footnote).foregroundStyle(.orange) }
                }
                if c.auth == .token {
                    Section {
                        SecureField(tr("Token ใหม่ (ถ้าต้องการเปลี่ยน)"), text: $newToken)
                    }
                }
                Section {
                    Button {
                        Task { @MainActor in
                            await manager.connect(c, token: newToken.isEmpty ? nil : newToken)
                            newToken = ""
                        }
                    } label: {
                        HStack {
                            Label(tr("เชื่อมต่อใหม่ / โหลดเครื่องมือใหม่"), systemImage: "arrow.clockwise")
                            Spacer()
                            if manager.busy.contains(c.id) { ProgressView().controlSize(.small) }
                        }
                    }
                    if c.auth == .oauth {
                        Button(tr("ออกจากระบบ")) { manager.disconnect(c) }
                    }
                    Button(tr("ลบการเชื่อมต่อนี้"), role: .destructive) {
                        manager.remove(c)
                        dismiss()
                    }
                }
                if !c.tools.isEmpty {
                    Section {
                        ForEach(c.tools, id: \.name) { t in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(t.name).font(.footnote.monospaced())
                                    if t.readOnly {
                                        Text(tr("อ่านอย่างเดียว")).font(.caption2).foregroundStyle(Theme.textTertiary)
                                    }
                                }
                                if !t.description.isEmpty {
                                    Text(t.description).font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(2)
                                }
                            }
                        }
                    } header: {
                        Text(trf("เครื่องมือ (%@)", c.tools.count))
                    }
                }
            }
        }
    }
}

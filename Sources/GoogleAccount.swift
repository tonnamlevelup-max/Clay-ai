import AuthenticationServices
import CryptoKit
import Foundation
import SwiftUI
import UIKit

// MARK: - Account

/// Sign in with Google (your own OAuth client ID) to use Gmail and Google Drive from Clay.
@MainActor
final class GoogleAccount: NSObject, ObservableObject {
    static let shared = GoogleAccount()

    struct Profile: Codable, Equatable {
        var name: String
        var email: String
        var picture: String?
    }

    @Published var clientID: String {
        didSet { UserDefaults.standard.set(clientID.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "google.clientID") }
    }
    @Published var wantsGmail: Bool { didSet { UserDefaults.standard.set(wantsGmail, forKey: "google.gmail") } }
    @Published var wantsDrive: Bool { didSet { UserDefaults.standard.set(wantsDrive, forKey: "google.drive") } }
    @Published private(set) var profile: Profile?
    @Published private(set) var grantedScopes: Set<String> = []
    @Published private(set) var isWorking = false
    @Published var lastError: String?

    /// Readable from anywhere (the prompt is built off the main actor).
    nonisolated(unsafe) static var snapshot: (signedIn: Bool, gmail: Bool, drive: Bool, email: String) = (false, false, false, "")

    private let tokenKey = "google.oauth"

    /// Claycover'Teams' own Google Cloud client (iOS, bundle app.mali.chat). Not a secret: iOS clients have none.
    static let defaultClientID = "501849782597-dpl4rnufkbsilsk3fb9c66g1hjdbecfp.apps.googleusercontent.com"
    /// Earlier built-in IDs: replaced automatically by the current one.
    private static let oldClientIDs = ["142088337166-6t0e1vlnp6ale7df3tsfmudm6oii0bue.apps.googleusercontent.com"]
    private var authSession: ASWebAuthenticationSession?

    static let gmailRead = "https://www.googleapis.com/auth/gmail.readonly"
    static let gmailCompose = "https://www.googleapis.com/auth/gmail.compose"
    static let driveRead = "https://www.googleapis.com/auth/drive.readonly"
    static let driveFile = "https://www.googleapis.com/auth/drive.file"

    var isSignedIn: Bool { profile != nil && OAuthTokens.load(tokenKey) != nil }
    /// Has a Google account in Clay. Stays true when the sign-in merely expires, so you're never locked out of your chats.
    var hasAccount: Bool { profile != nil }
    var hasGmail: Bool { grantedScopes.contains(Self.gmailRead) }
    var hasDrive: Bool { grantedScopes.contains(Self.driveRead) }

    private override init() {
        let d = UserDefaults.standard
        let saved = d.string(forKey: "google.clientID") ?? ""
        clientID = (saved.isEmpty || Self.oldClientIDs.contains(saved)) ? Self.defaultClientID : saved
        wantsGmail = d.object(forKey: "google.gmail") as? Bool ?? true
        wantsDrive = d.object(forKey: "google.drive") as? Bool ?? true
        if let data = d.data(forKey: "google.profile") { profile = try? JSONDecoder().decode(Profile.self, from: data) }
        grantedScopes = Set(d.stringArray(forKey: "google.scopes") ?? [])
        super.init()
        refreshSnapshot()
    }

    private func refreshSnapshot() {
        Self.snapshot = (isSignedIn, isSignedIn && hasGmail, isSignedIn && hasDrive, profile?.email ?? "")
    }

    /// "123-abc.apps.googleusercontent.com" → "com.googleusercontent.apps.123-abc"
    private var redirectScheme: String? {
        let id = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = ".apps.googleusercontent.com"
        guard id.hasSuffix(suffix) else { return nil }
        return "com.googleusercontent.apps." + id.dropLast(suffix.count)
    }

    // MARK: Sign in / out

    func signIn() async {
        lastError = nil
        guard let scheme = redirectScheme else {
            lastError = tr("Client ID ไม่ถูกต้อง ต้องลงท้ายด้วย .apps.googleusercontent.com")
            return
        }
        isWorking = true
        defer { isWorking = false }

        var scopes = ["openid", "email", "profile"]
        if wantsGmail { scopes += [Self.gmailRead, Self.gmailCompose] }
        if wantsDrive { scopes += [Self.driveRead, Self.driveFile] }

        let redirect = scheme + ":/oauth2redirect"
        let verifier = Self.random(64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        let state = Self.random(24)
        var comps = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: clientID.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
        ]
        guard let url = comps.url else { return }

        do {
            let callback: URL = try await withCheckedThrowingContinuation { cont in
                let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { url, error in
                    if let url = url { cont.resume(returning: url) } else { cont.resume(throwing: error ?? MCPError.cancelled) }
                }
                session.presentationContextProvider = self
                session.prefersEphemeralWebBrowserSession = false
                self.authSession = session
                if !session.start() { cont.resume(throwing: MCPError.cancelled) }
            }
            authSession = nil
            let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if let err = items.first(where: { $0.name == "error" })?.value {
                throw MCPError.rpc(err == "access_denied" ? tr("คุณไม่ได้อนุญาต หรือบัญชีนี้ยังไม่ได้อยู่ใน Test users") : err)
            }
            guard items.first(where: { $0.name == "state" })?.value == state,
                  let code = items.first(where: { $0.name == "code" })?.value else {
                throw MCPError.rpc(tr("ล็อกอินไม่สำเร็จ"))
            }
            let (tokens, granted) = try await token([
                "client_id": clientID.trimmingCharacters(in: .whitespacesAndNewlines),
                "code": code,
                "code_verifier": verifier,
                "grant_type": "authorization_code",
                "redirect_uri": redirect,
            ])
            tokens.save(tokenKey)
            grantedScopes = granted
            UserDefaults.standard.set(Array(granted), forKey: "google.scopes")
            try await loadProfile()
        } catch {
            authSession = nil
            if (error as? ASWebAuthenticationSessionError)?.code != .canceledLogin {
                lastError = error.localizedDescription
            }
        }
        refreshSnapshot()
    }

    func signOut() {
        if let tokens = OAuthTokens.load(tokenKey) {
            // Revoke at Google too (best effort).
            var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/revoke?token=\(tokens.refreshToken ?? tokens.accessToken)")!)
            req.httpMethod = "POST"
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            URLSession.shared.dataTask(with: req).resume()
        }
        Keychain.set("", for: tokenKey)
        profile = nil
        grantedScopes = []
        UserDefaults.standard.removeObject(forKey: "google.profile")
        UserDefaults.standard.removeObject(forKey: "google.scopes")
        refreshSnapshot()
    }

    private func loadProfile() async throws {
        let json = try await getJSON("https://www.googleapis.com/oauth2/v3/userinfo")
        let p = Profile(name: json["name"] as? String ?? "", email: json["email"] as? String ?? "", picture: json["picture"] as? String)
        profile = p
        if let data = try? JSONEncoder().encode(p) { UserDefaults.standard.set(data, forKey: "google.profile") }
    }

    // MARK: Tokens

    private func token(_ form: [String: String]) async throws -> (OAuthTokens, Set<String>) {
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? $0.value)" }
            .joined(separator: "&").data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: req)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard let access = json["access_token"] as? String else {
            let err = json["error"] as? String ?? "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"
            throw MCPError.rpc(err == "invalid_grant" ? tr("การล็อกอิน Google หมดอายุ กรุณาล็อกอินใหม่ (แอปโหมดทดสอบต้องล็อกอินใหม่ทุก 7 วัน)") : err)
        }
        let expires = (json["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        let tokens = OAuthTokens(accessToken: access, refreshToken: json["refresh_token"] as? String,
                                 expiresAt: Date().addingTimeInterval(expires - 60))
        let scopes = Set((json["scope"] as? String ?? "").split(separator: " ").map(String.init))
        return (tokens, scopes)
    }

    func accessToken() async throws -> String {
        guard var tokens = OAuthTokens.load(tokenKey) else { throw MCPError.rpc(tr("ยังไม่ได้ล็อกอิน Google (ตั้งค่า → ความสามารถ → Google)")) }
        if tokens.isExpired {
            guard let refresh = tokens.refreshToken else { throw MCPError.needsSignIn }
            do {
                let (fresh, _) = try await token([
                    "client_id": clientID.trimmingCharacters(in: .whitespacesAndNewlines),
                    "refresh_token": refresh,
                    "grant_type": "refresh_token",
                ])
                tokens = OAuthTokens(accessToken: fresh.accessToken, refreshToken: fresh.refreshToken ?? refresh, expiresAt: fresh.expiresAt)
                tokens.save(tokenKey)
            } catch {
                lastError = error.localizedDescription
                throw error
            }
        }
        return tokens.accessToken
    }

    // MARK: HTTP

    private func request(_ url: String, method: String = "GET", body: Data? = nil, contentType: String? = nil) async throws -> Data {
        guard let u = URL(string: url) else { throw MCPError.badResponse }
        let bearer = try await accessToken()
        var req = URLRequest(url: u)
        req.httpMethod = method
        req.timeoutInterval = 60
        req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        if let ct = contentType { req.setValue(ct, forHTTPHeaderField: "Content-Type") }
        req.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let message = ((json?["error"] as? [String: Any])?["message"] as? String) ?? String(decoding: data.prefix(300), as: UTF8.self)
            if status == 403 && message.lowercased().contains("has not been used") {
                throw MCPError.rpc(tr("ยังไม่ได้เปิด API นี้ใน Google Cloud (Gmail API / Google Drive API)"))
            }
            throw MCPError.http(status, message)
        }
        return data
    }

    private func getJSON(_ url: String) async throws -> [String: Any] {
        let data = try await request(url)
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    private static func q(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? s }

    // MARK: Gmail

    func gmailSearch(_ query: String, max: Int) async throws -> String {
        let list = try await getJSON("https://gmail.googleapis.com/gmail/v1/users/me/messages?maxResults=\(min(max, 20))&q=\(Self.q(query))")
        let ids = (list["messages"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        guard !ids.isEmpty else { return "No emails match \"\(query)\"." }
        var lines = ["Emails matching \"\(query)\" (newest first):"]
        for id in ids {
            let m = try await getJSON("https://gmail.googleapis.com/gmail/v1/users/me/messages/\(id)?format=metadata&metadataHeaders=From&metadataHeaders=Subject&metadataHeaders=Date")
            let headers = Self.headers(m["payload"] as? [String: Any])
            let unread = (m["labelIds"] as? [String] ?? []).contains("UNREAD")
            lines.append("- id=\(id)\(unread ? " [unread]" : "") | \(headers["date"] ?? "") | From: \(headers["from"] ?? "") | Subject: \(headers["subject"] ?? "(no subject)")\n  \(m["snippet"] as? String ?? "")")
        }
        return lines.joined(separator: "\n")
    }

    func gmailRead(_ id: String) async throws -> String {
        let m = try await getJSON("https://gmail.googleapis.com/gmail/v1/users/me/messages/\(Self.q(id))?format=full")
        let payload = m["payload"] as? [String: Any]
        let h = Self.headers(payload)
        var body = Self.bodyText(payload, mime: "text/plain")
        if body.isEmpty { body = Self.stripHTML(Self.bodyText(payload, mime: "text/html")) }
        if body.count > 12000 { body = String(body.prefix(12000)) + "\n…(truncated)" }
        return "From: \(h["from"] ?? "")\nTo: \(h["to"] ?? "")\nDate: \(h["date"] ?? "")\nSubject: \(h["subject"] ?? "")\n\n\(body)"
    }

    /// Creates a draft (send=false) or sends the mail (send=true).
    func gmailCompose(to: String, subject: String, body: String, send: Bool) async throws -> String {
        let encodedSubject = "=?UTF-8?B?" + Data(subject.utf8).base64EncodedString() + "?="
        let mime = [
            "To: \(to)",
            "Subject: \(encodedSubject)",
            "MIME-Version: 1.0",
            "Content-Type: text/plain; charset=\"UTF-8\"",
            "Content-Transfer-Encoding: base64",
            "",
            Data(body.utf8).base64EncodedString(options: .lineLength76Characters),
        ].joined(separator: "\r\n")
        let raw = Data(mime.utf8).base64URL
        let json: [String: Any] = send ? ["raw": raw] : ["message": ["raw": raw]]
        let url = send ? "https://gmail.googleapis.com/gmail/v1/users/me/messages/send"
                       : "https://gmail.googleapis.com/gmail/v1/users/me/drafts"
        let data = try await request(url, method: "POST", body: try JSONSerialization.data(withJSONObject: json), contentType: "application/json")
        let result = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return send ? "Sent to \(to) (id \(result["id"] as? String ?? "?"))." : "Draft saved in Gmail (id \(result["id"] as? String ?? "?")). The user can review and send it from Gmail."
    }

    private static func headers(_ payload: [String: Any]?) -> [String: String] {
        var out: [String: String] = [:]
        for h in payload?["headers"] as? [[String: Any]] ?? [] {
            if let n = h["name"] as? String, let v = h["value"] as? String { out[n.lowercased()] = v }
        }
        return out
    }

    private static func bodyText(_ part: [String: Any]?, mime: String) -> String {
        guard let part = part else { return "" }
        if (part["mimeType"] as? String) == mime,
           let data = (part["body"] as? [String: Any])?["data"] as? String,
           let decoded = Data(base64URLEncoded: data), let text = String(data: decoded, encoding: .utf8) {
            return text
        }
        for child in part["parts"] as? [[String: Any]] ?? [] {
            let t = bodyText(child, mime: mime)
            if !t.isEmpty { return t }
        }
        return ""
    }

    static func stripHTML(_ html: String) -> String {
        var s = html.replacingOccurrences(of: "<(script|style)[^>]*>[\\s\\S]*?</\\1>", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "<br\\s*/?>|</p>|</div>|</tr>", with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"")
        s = s.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Drive

    func driveSearch(_ query: String) async throws -> String {
        let fields = "files(id,name,mimeType,modifiedTime,webViewLink)"
        var url = "https://www.googleapis.com/drive/v3/files?pageSize=15&fields=\(Self.q(fields))"
        let text = query.trimmingCharacters(in: .whitespaces)
        if text.isEmpty {
            url += "&orderBy=modifiedTime%20desc&q=\(Self.q("trashed = false"))"
        } else {
            let safe = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
            url += "&q=\(Self.q("(name contains '\(safe)' or fullText contains '\(safe)') and trashed = false"))"
        }
        let json = try await getJSON(url)
        let files = json["files"] as? [[String: Any]] ?? []
        guard !files.isEmpty else { return "No Drive files match \"\(query)\"." }
        var lines = [text.isEmpty ? "Recent Drive files:" : "Drive files matching \"\(query)\":"]
        for f in files {
            let kind = (f["mimeType"] as? String ?? "").replacingOccurrences(of: "application/vnd.google-apps.", with: "google-")
            lines.append("- id=\(f["id"] as? String ?? "") | \(f["name"] as? String ?? "") | \(kind) | modified \(f["modifiedTime"] as? String ?? "") | \(f["webViewLink"] as? String ?? "")")
        }
        return lines.joined(separator: "\n")
    }

    func driveRead(_ id: String) async throws -> String {
        let meta = try await getJSON("https://www.googleapis.com/drive/v3/files/\(Self.q(id))?fields=id,name,mimeType,webViewLink")
        let mime = meta["mimeType"] as? String ?? ""
        let name = meta["name"] as? String ?? id
        let data: Data
        switch mime {
        case "application/vnd.google-apps.document", "application/vnd.google-apps.presentation":
            data = try await request("https://www.googleapis.com/drive/v3/files/\(Self.q(id))/export?mimeType=text/plain")
        case "application/vnd.google-apps.spreadsheet":
            data = try await request("https://www.googleapis.com/drive/v3/files/\(Self.q(id))/export?mimeType=text/csv")
        default:
            guard mime.hasPrefix("text/") || mime.contains("json") || mime.contains("csv") || mime.contains("xml") else {
                return "\"\(name)\" is a \(mime) file; Clay can only read Google Docs, Sheets, Slides and text files. Link: \(meta["webViewLink"] as? String ?? "")"
            }
            data = try await request("https://www.googleapis.com/drive/v3/files/\(Self.q(id))?alt=media")
        }
        var text = String(decoding: data, as: UTF8.self)
        if text.count > 15000 { text = String(text.prefix(15000)) + "\n…(truncated)" }
        return "File: \(name) (\(mime))\nLink: \(meta["webViewLink"] as? String ?? "")\n\n\(text)"
    }

    /// Creates a Google Doc from plain text.
    func driveCreateDoc(title: String, text: String) async throws -> String {
        let boundary = "clay-" + Self.random(16)
        let metadata = try JSONSerialization.data(withJSONObject: ["name": title, "mimeType": "application/vnd.google-apps.document"])
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8))
        body.append(metadata)
        body.append(Data("\r\n--\(boundary)\r\nContent-Type: text/plain; charset=UTF-8\r\n\r\n".utf8))
        body.append(Data(text.utf8))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let data = try await request("https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,name,webViewLink",
                                     method: "POST", body: body, contentType: "multipart/related; boundary=\(boundary)")
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return "Created Google Doc \"\(json["name"] as? String ?? title)\": \(json["webViewLink"] as? String ?? "")"
    }

    private static func random(_ n: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<n).map { _ in chars.randomElement()! })
    }
}

extension GoogleAccount: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap { $0.windows }
                .first { $0.isKeyWindow } ?? ASPresentationAnchor()
        }
    }
}

extension Data {
    init?(base64URLEncoded s: String) {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        self.init(base64Encoded: b)
    }
}

// MARK: - Prompt

enum GooglePrompt {
    static func instructions() -> String? {
        let s = GoogleAccount.snapshot
        guard s.signedIn, s.gmail || s.drive else { return nil }
        var text = "Google: the user signed in to Clay with Google (\(s.email)). Use these actions (results come back to you in a follow-up message):"
        if s.gmail {
            text += """

            - gmail.search query="…" max="10" — Gmail search syntax works (from:, subject:, is:unread, newer_than:2d, has:attachment). Returns ids, senders, subjects and snippets.
            - gmail.read id="…" — the full text of one email.
            - gmail.draft to="email" subject="…" — body = the email text; saves a draft in Gmail.
            - gmail.send to="email" subject="…" — body = the email text; sends after the user taps Allow. Prefer gmail.draft unless the user clearly asked to send.
            """
        }
        if s.drive {
            text += """

            - drive.search query="…" — Drive files by name or content (empty query = recent files). Returns ids and links.
            - drive.read id="…" — the text of a Google Doc, Sheet (as CSV), Slides or text file.
            - drive.create title="…" — body = the text; creates a new Google Doc and returns its link.
            """
        }
        return text
    }
}

// MARK: - Settings UI

struct GoogleAccountView: View {
    @ObservedObject private var google = GoogleAccount.shared
    @State private var showGuide = false

    var body: some View {
        SettingsPage(title: "Google") {
            if let p = google.profile, google.isSignedIn {
                Section {
                    HStack(spacing: 14) {
                        AsyncImage(url: p.picture.flatMap({ URL(string: $0) })) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(Theme.textTertiary)
                        }
                        .frame(width: 48, height: 48)
                        .clipShape(Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).font(.headline)
                            Text(p.email).font(.footnote).foregroundStyle(Theme.textSecondary)
                        }
                    }
                    Label(google.hasGmail ? tr("Gmail: อ่าน ค้นหา ร่าง และส่งอีเมล") : tr("Gmail: ไม่ได้อนุญาต"),
                          systemImage: google.hasGmail ? "checkmark.circle.fill" : "minus.circle")
                    Label(google.hasDrive ? tr("Drive: ค้นหา อ่าน และสร้าง Google Docs") : tr("Drive: ไม่ได้อนุญาต"),
                          systemImage: google.hasDrive ? "checkmark.circle.fill" : "minus.circle")
                    if let e = google.lastError {
                        Text(e).font(.footnote).foregroundStyle(.orange)
                    }
                } footer: {
                    Text(tr("สั่งในแชตได้เลย เช่น \"สรุปอีเมลที่ยังไม่อ่านวันนี้\" หรือ \"หาไฟล์งบประมาณใน Drive\""))
                }
                Section {
                    Button {
                        Task { await google.signIn() }
                    } label: {
                        Label(tr("ล็อกอินใหม่ / เปลี่ยนสิทธิ์"), systemImage: "arrow.clockwise")
                    }
                    Button(tr("ออกจากระบบ Google"), role: .destructive) { google.signOut() }
                }
            } else {
                Section {
                    TextField("xxxxxxxx.apps.googleusercontent.com", text: $google.clientID)
                        .font(.footnote.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Toggle("Gmail", isOn: $google.wantsGmail)
                    Toggle("Google Drive", isOn: $google.wantsDrive)
                } header: {
                    Text("Client ID")
                } footer: {
                    Text(tr("ต้องสร้าง Client ID ของคุณเองใน Google Cloud ครั้งเดียว (ฟรี) ดูวิธีด้านล่าง"))
                }
                Section {
                    Button {
                        Task { await google.signIn() }
                    } label: {
                        HStack {
                            Spacer()
                            if google.isWorking {
                                ProgressView()
                            } else {
                                Label(tr("ล็อกอินด้วย Google"), systemImage: "person.badge.key")
                                    .font(.body.weight(.semibold))
                            }
                            Spacer()
                        }
                    }
                    .disabled(google.clientID.trimmingCharacters(in: .whitespaces).isEmpty || google.isWorking)
                    if let e = google.lastError {
                        Text(e).font(.footnote).foregroundStyle(.orange)
                    }
                }
            }

            Section {
                DisclosureGroup(isExpanded: $showGuide) {
                    Text(Self.guide)
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled)
                    Link(destination: URL(string: "https://console.cloud.google.com/apis/credentials")!) {
                        Label(tr("เปิด Google Cloud Console"), systemImage: "arrow.up.right.square")
                    }
                } label: {
                    Label(tr("วิธีสร้าง Client ID (ทำครั้งเดียว)"), systemImage: "list.number")
                }
            }
        }
    }

    static var guide: String {
        tr("""
        1. เข้า console.cloud.google.com แล้วสร้างโปรเจกต์ใหม่ (ชื่ออะไรก็ได้ เช่น Clay)
        2. เมนู APIs & Services → Library → เปิด \"Gmail API\" และ \"Google Drive API\"
        3. เมนู Google Auth Platform (OAuth consent screen) → Get started → ตั้งชื่อแอป Clay, เลือก External
        4. ในหน้า Audience → Test users → เพิ่มอีเมล Google ของคุณ (และของเพื่อนที่จะใช้)
        5. ในหน้า Data Access → Add scopes → เพิ่ม gmail.readonly, gmail.compose, drive.readonly, drive.file
        6. หน้า Clients → Create client → เลือก iOS → Bundle ID ใส่ app.mali.chat → Create
        7. คัดลอก Client ID (ลงท้ายด้วย .apps.googleusercontent.com) มาวางในช่องด้านบน แล้วกดล็อกอิน
        8. ตอนล็อกอินจะขึ้นว่า \"Google hasn't verified this app\" ให้กด Continue (เพราะเป็นแอปของคุณเอง)

        หมายเหตุ: แอปที่อยู่ในโหมด Testing ต้องล็อกอินใหม่ทุก 7 วัน
        """)
    }
}

import Contacts
import EventKit
import Foundation
import MessageUI
import SwiftUI
import UIKit
import UserNotifications
import WebKit

// MARK: - Model

/// One thing the AI asked the app to do, written in its reply as
/// <action type="calendar.create" title="…" start="2026-12-15T14:00">optional body</action>
struct AgentAction: Hashable {
    let index: Int
    let type: String
    let attrs: [String: String]
    let body: String
    let isComplete: Bool

    var kind: AgentKind { AgentKind(rawValue: type.lowercased()) ?? .unknown }

    func attr(_ key: String) -> String? {
        guard let v = attrs[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return nil }
        return v
    }

    var trimmedBody: String? {
        let b = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return b.isEmpty ? nil : b
    }
}

enum AgentKind: String, CaseIterable {
    case calendarRead = "calendar.read"
    case calendarCreate = "calendar.create"
    case reminderRead = "reminder.read"
    case reminderCreate = "reminder.create"
    case contactsFind = "contacts.find"
    case alarm
    case timer
    case maps
    case open
    case call
    case message
    case shortcut
    case browser
    case chatsSearch = "chats.search"
    case mcp
    case codeRun = "code.run"
    case gmailSearch = "gmail.search"
    case gmailRead = "gmail.read"
    case gmailDraft = "gmail.draft"
    case gmailSend = "gmail.send"
    case driveSearch = "drive.search"
    case driveRead = "drive.read"
    case driveCreate = "drive.create"
    case image
    case imageEdit = "image.edit"
    case unknown

    /// Looks something up; the result goes back to the AI, which then answers.
    var isRead: Bool { self == .calendarRead || self == .reminderRead || self == .contactsFind || self == .browser || self == .chatsSearch || self == .mcp || self == .codeRun || isGoogle }

    var isGoogle: Bool {
        [.gmailSearch, .gmailRead, .gmailDraft, .gmailSend, .driveSearch, .driveRead, .driveCreate].contains(self)
    }
    /// Leaves Clay for another app (or a send sheet).
    var opensApp: Bool { [.maps, .open, .call, .message, .shortcut].contains(self) }
    var canUndo: Bool { [.calendarCreate, .reminderCreate, .alarm, .timer].contains(self) }

    var icon: String {
        switch self {
        case .calendarRead, .calendarCreate: return "calendar"
        case .reminderRead, .reminderCreate: return "checklist"
        case .contactsFind: return "person.crop.circle"
        case .alarm: return "alarm"
        case .timer: return "timer"
        case .maps: return "map"
        case .open: return "arrow.up.forward.app"
        case .call: return "phone"
        case .message: return "bubble.left.and.text.bubble.right"
        case .shortcut: return "square.stack.3d.up"
        case .browser: return "globe"
        case .chatsSearch: return "text.magnifyingglass"
        case .mcp: return "puzzlepiece.extension"
        case .codeRun: return "chevron.left.forwardslash.chevron.right"
        case .gmailSearch, .gmailRead: return "envelope"
        case .gmailDraft: return "envelope.badge"
        case .gmailSend: return "paperplane"
        case .driveSearch, .driveRead: return "externaldrive"
        case .driveCreate: return "doc.badge.plus"
        case .image: return "photo"
        case .imageEdit: return "wand.and.stars"
        case .unknown: return "questionmark.circle"
        }
    }

    var title: String {
        switch self {
        case .calendarRead: return tr("ดูปฏิทิน")
        case .calendarCreate: return tr("เพิ่มในปฏิทิน")
        case .reminderRead: return tr("ดูรายการเตือนความจำ")
        case .reminderCreate: return tr("เพิ่มเตือนความจำ")
        case .contactsFind: return tr("ค้นหารายชื่อ")
        case .alarm: return tr("ตั้งปลุก")
        case .timer: return tr("จับเวลา")
        case .maps: return tr("แผนที่")
        case .open: return tr("เปิดแอป")
        case .call: return tr("โทร")
        case .message: return tr("ส่งข้อความ")
        case .shortcut: return tr("คำสั่งลัด")
        case .browser: return tr("ใช้เบราว์เซอร์")
        case .chatsSearch: return tr("ค้นแชตเก่า")
        case .mcp: return "Connector"
        case .codeRun: return tr("รันโค้ด")
        case .gmailSearch: return tr("ค้นหาอีเมล")
        case .gmailRead: return tr("อ่านอีเมล")
        case .gmailDraft: return tr("ร่างอีเมลใน Gmail")
        case .gmailSend: return tr("ส่งอีเมล")
        case .driveSearch: return tr("ค้นหาใน Drive")
        case .driveRead: return tr("อ่านไฟล์ใน Drive")
        case .driveCreate: return tr("สร้าง Google Doc")
        case .image: return tr("สร้างรูปภาพ")
        case .imageEdit: return tr("แก้รูป")
        case .unknown: return tr("คำสั่ง")
        }
    }
}

/// What happened when an action ran. Saved with the message so it never runs twice.
struct AgentResult: Codable, Hashable {
    enum Status: String, Codable {
        case done, failed, ready
    }
    var status: Status
    var detail: String = ""
    var undoID: String? = nil
    var undone: Bool = false
    var needsSettings: Bool = false
    /// Browser tasks: what the AI did, step by step.
    var steps: [BrowserStep] = []
    /// Code runs: charts the code drew.
    var images: [ImageAttachment] = []

    enum CodingKeys: String, CodingKey {
        case status, detail, undoID, undone, needsSettings, steps, images
    }
}

extension AgentResult {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(status: (try? c.decode(Status.self, forKey: .status)) ?? .failed)
        detail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
        undoID = try c.decodeIfPresent(String.self, forKey: .undoID)
        undone = try c.decodeIfPresent(Bool.self, forKey: .undone) ?? false
        needsSettings = try c.decodeIfPresent(Bool.self, forKey: .needsSettings) ?? false
        steps = (try? c.decodeIfPresent([BrowserStep].self, forKey: .steps)) ?? []
        images = (try? c.decodeIfPresent([ImageAttachment].self, forKey: .images)) ?? []
    }
}

/// A message or e-mail for the user to review and send in Clay.
struct ComposeRequest: Identifiable {
    enum Kind { case sms, email }
    let id = UUID()
    var kind: Kind
    var recipients: [String]
    var subject: String
    var body: String
}

// MARK: - Prompt

enum AgentPrompt {
    static func instructions(shortcuts: [String], mapsApp: String, browser: Bool = false) -> String {
        let tz = TimeZone.current.identifier
        var text = """
        Agent actions: you can act on the user's iPhone through the Clay app. When the user asks you to DO something (add an event, set a reminder or alarm, open an app, navigate somewhere, call or message someone, run a shortcut) or asks about their calendar, reminders or contacts, include an action tag in your reply:
        <action type="TYPE" attribute="value">optional body</action>

        Look things up (the app runs these and sends you the results in a follow-up message; then answer the user):
        - calendar.read from="YYYY-MM-DD" to="YYYY-MM-DD" — events in that range (inclusive).
        - reminder.read — the user's open reminders.
        - contacts.find name="…" — phone numbers and e-mails of matching contacts.
        - code.run language="python|javascript" — body = the code. Runs on the user's phone (Python via Pyodide with numpy, pandas, matplotlib; no internet or files) and you get the output; matplotlib charts are shown to the user. Use it for exact calculations, data analysis, simulations and charts from data. print() the results you need.
        - chats.search query="…" — searches the user's past Clay chats (titles and messages) and returns matching excerpts. Use it when the user refers to something from an earlier chat ("what did we decide about…", "ที่เคยคุยเรื่อง…"). Use short keywords in the language the chat was likely in.

        \(browser ? browserLine : "")
        Do things:
        - calendar.create title="…" start="YYYY-MM-DDTHH:mm" end="YYYY-MM-DDTHH:mm" location="…" alert="15" — body = notes. For an all-day event give start="YYYY-MM-DD" only. If no end is given it lasts 1 hour. alert = minutes before (optional).
        - reminder.create title="…" due="YYYY-MM-DDTHH:mm" — due is optional; body = notes.
        - alarm time="HH:mm" (or "YYYY-MM-DDTHH:mm") label="…" — a Clay alert with sound at that time (the next occurrence of HH:mm).
        - timer minutes="10" (or seconds="90") label="…" — an alert after that long.
        - maps destination="…" origin="…" mode="driving|walking|transit|bicycling|motorcycle" navigate="true" — directions (origin defaults to the current location; navigate="true" starts turn-by-turn). For "find X near me" use maps query="coffee shop" instead of destination.
        - open app="youtube|spotify|applemusic|line|instagram|facebook|messenger|tiktok|x|whatsapp|gmail|chrome|photos|notes|calendar|reminders|mail|shortcuts|settings" query="…" — opens the app (query searches inside YouTube, Spotify and Apple Music). open url="https://…" opens a web page.
        - call to="contact name or phone number"
        - message app="sms|line|whatsapp|email" to="contact name, number or e-mail" subject="…" — body = the message text, written ready to send in the user's voice. SMS and e-mail open a send sheet, LINE opens LINE with the text filled in; the user picks the chat and taps send.
        - shortcut name="exact shortcut name" — runs one of the user's Shortcuts; body = text input for it (optional).

        Rules:
        - Dates and times are the user's local time (\(tz)). Work out relative dates ("tomorrow", "next Friday", "พรุ่งนี้บ่ายสอง") from the current date and time above. Always use the Gregorian calendar and 24-hour times.
        - Write one short sentence before the tag saying what you're doing. Don't claim it worked; the app shows the result right under your message.
        - Only use actions when the user asks for them. Ask a short question instead if something essential is missing (who to message, what time).
        - Use several tags in one reply when the request needs several steps. After a lookup, stop and wait for the results before acting on them.
        - You can't tap buttons inside other apps, read other apps' screens, or send messages without the user tapping send. Say so honestly if asked.
        - The default map app is \(mapsApp == "apple" ? "Apple Maps" : "Google Maps").
        """
        let names = shortcuts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if names.isEmpty {
            text += "\n- The user hasn't listed any Shortcuts yet. For things only Shortcuts can do (turn Wi-Fi or Bluetooth on/off, shut down, set a system alarm, change brightness), explain that they can create a shortcut in the Shortcuts app and add its name in Clay → Settings → Capabilities → Agent → My Shortcuts."
        } else {
            text += "\n- The user's Shortcuts you can run: " + names.map { "\"\($0)\"" }.joined(separator: ", ") + ". Prefer these when they match the request."
        }
        return text
    }

    static let browserLine = """
    - browser url="https://… (optional start page)" — body = the task in plain words, e.g. <action type="browser" url="https://www.majorcineplex.com">Find tonight's showtimes for Avatar at the Major branch nearest to Siam Paragon</action>. A browser agent inside Clay does it on real websites (searching, clicking, reading, filling forms) and you get back what it found. Use it when the user asks you to use a website, check something live on a specific site, or do something on the web. It can't use native apps. It pauses for the user at CAPTCHAs, sign-ins and before anything that buys, books or sends. Give one complete task per tag.

    """

    /// Hidden follow-up message that hands lookup results back to the AI.
    static func resultsMessage(_ reports: [String]) -> String {
        "[Clay app: results of your lookup actions. The user can't see this message. Continue your reply to the user using these results; don't repeat the lookup.]\n\n"
            + reports.joined(separator: "\n\n")
    }
}

// MARK: - Dates

enum AgentDates {
    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = format
        return f
    }

    private static let dateTimeFormats = ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm"]
    private static let gregorian: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }()

    /// Parses what the AI wrote. `allDay` is true for a date without a time.
    static func parse(_ raw: String?) -> (date: Date, allDay: Bool)? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        if let d = iso.date(from: s) { return (d, false) }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: s) { return (d, false) }
        // Drop a trailing zone the formatters above didn't take.
        if s.hasSuffix("Z") { s.removeLast() }
        for format in dateTimeFormats {
            if let d = formatter(format).date(from: s) { return (d, false) }
        }
        if let d = formatter("yyyy-MM-dd").date(from: s) { return (d, true) }
        // "HH:mm" → the next time it comes round.
        if let t = formatter("HH:mm").date(from: s) {
            let parts = gregorian.dateComponents([.hour, .minute], from: t)
            let now = Date()
            if let next = gregorian.nextDate(after: now, matching: parts, matchingPolicy: .nextTime) {
                return (next, false)
            }
        }
        return nil
    }

    static func startOfDay(_ d: Date) -> Date { gregorian.startOfDay(for: d) }
    static func endOfDay(_ d: Date) -> Date {
        gregorian.date(byAdding: DateComponents(day: 1, second: -1), to: startOfDay(d)) ?? d
    }
    static func adding(_ c: DateComponents, to d: Date) -> Date { gregorian.date(byAdding: c, to: d) ?? d }
    static func components(_ d: Date, allDay: Bool) -> DateComponents {
        gregorian.dateComponents(allDay ? [.year, .month, .day] : [.year, .month, .day, .hour, .minute], from: d)
    }

    /// For the AI: unambiguous English.
    static func machine(_ d: Date, allDay: Bool = false) -> String {
        formatter(allDay ? "EEE d MMM yyyy" : "EEE d MMM yyyy HH:mm").string(from: d)
    }

    /// For the user, in the app language.
    static func display(_ d: Date, allDay: Bool = false) -> String {
        let f = DateFormatter()
        f.locale = L10n.language.locale
        f.calendar = Calendar(identifier: L10n.language == .th ? .buddhist : .gregorian)
        f.setLocalizedDateFormatFromTemplate(allDay ? "EEEdMMM" : "EEEdMMMHHmm")
        return f.string(from: d)
    }

    static func displayTime(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = L10n.language.locale
        f.setLocalizedDateFormatFromTemplate("HHmm")
        return f.string(from: d)
    }
}

// MARK: - Executor

@MainActor
final class AgentExecutor {
    static let shared = AgentExecutor()

    struct Outcome {
        var result: AgentResult
        /// Text sent back to the AI (lookups only).
        var report: String? = nil
        /// True if this action took the user to another app or opened a send sheet.
        var opened = false
        var compose: ComposeRequest? = nil
    }

    private let events = EKEventStore()
    private let contacts = CNContactStore()
    /// Set by the chat screen: searches past chats and returns (report for the AI, number of chats found).
    var chatSearcher: ((String) -> (report: String, count: Int))?
    /// Set by the chat screen: pictures in the conversation before a message, newest first.
    var imageFinder: ((UUID) -> [ImageAttachment])?

    private init() {}

    // MARK: Run

    func run(_ action: AgentAction, settings: AppSettings, allowOpen: Bool, key: String = "", confirmed: Bool = false) async -> Outcome {
        switch action.kind {
        case .mcp: return await mcp(action, confirmed: confirmed)
        case .codeRun: return await runCode(action)
        case .image: return await generateImage(action, settings: settings)
        case .imageEdit: return await editImage(action, settings: settings, key: key)
        case .gmailSearch, .gmailRead, .gmailDraft, .gmailSend, .driveSearch, .driveRead, .driveCreate:
            return await google(action, confirmed: confirmed)
        case .browser: return await browser(action, settings: settings, key: key)
        case .chatsSearch:
            guard let query = action.attr("query") ?? action.trimmedBody else { return failed(tr("ไม่มีคำค้นหา")) }
            guard let search = chatSearcher else { return failed(tr("ค้นแชตไม่ได้ตอนนี้")) }
            let found = search(query)
            return Outcome(result: AgentResult(status: .done, detail: trf("พบ %@ แชต", found.count)), report: found.report)
        case .calendarRead: return await calendarRead(action)
        case .calendarCreate: return await calendarCreate(action)
        case .reminderRead: return await reminderRead()
        case .reminderCreate: return await reminderCreate(action)
        case .contactsFind: return await contactsFind(action)
        case .alarm: return await alarm(action)
        case .timer: return await timer(action)
        case .maps: return await maps(action, settings: settings, allowOpen: allowOpen)
        case .open: return await openApp(action, allowOpen: allowOpen)
        case .call: return await call(action, allowOpen: allowOpen)
        case .message: return await message(action, allowOpen: allowOpen)
        case .shortcut: return await shortcut(action, allowOpen: allowOpen)
        case .unknown:
            return Outcome(result: AgentResult(status: .failed, detail: tr("ไม่รู้จักคำสั่งนี้")))
        }
    }

    func undo(_ kind: AgentKind, id: String) -> Bool {
        switch kind {
        case .calendarCreate:
            guard let event = events.event(withIdentifier: id) else { return false }
            return (try? events.remove(event, span: .thisEvent, commit: true)) != nil
        case .reminderCreate:
            guard let reminder = events.calendarItem(withIdentifier: id) as? EKReminder else { return false }
            return (try? events.remove(reminder, commit: true)) != nil
        case .alarm, .timer:
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
            LiveActivityManager.shared.endTimer(id: id)
            return true
        default:
            return false
        }
    }

    // MARK: Google

    private func google(_ a: AgentAction, confirmed: Bool) async -> Outcome {
        let g = GoogleAccount.shared
        guard g.isSignedIn else {
            return failed(tr("ยังไม่ได้ล็อกอิน Google (ตั้งค่า → ความสามารถ → Google)"))
        }
        if a.kind.rawValue.hasPrefix("gmail") && !g.hasGmail { return failed(tr("ยังไม่ได้อนุญาต Gmail ล็อกอิน Google ใหม่แล้วเปิด Gmail")) }
        if a.kind.rawValue.hasPrefix("drive") && !g.hasDrive { return failed(tr("ยังไม่ได้อนุญาต Drive ล็อกอิน Google ใหม่แล้วเปิด Google Drive")) }
        do {
            switch a.kind {
            case .gmailSearch:
                let query = a.attr("query") ?? a.trimmedBody ?? "in:inbox"
                let report = try await g.gmailSearch(query, max: Int(a.attr("max") ?? "") ?? 10)
                return Outcome(result: AgentResult(status: .done, detail: query), report: report)
            case .gmailRead:
                guard let id = a.attr("id") else { return failed(tr("ไม่ได้ระบุอีเมลที่จะอ่าน")) }
                let report = try await g.gmailRead(id)
                let subject = report.components(separatedBy: "\n").first { $0.hasPrefix("Subject: ") }?.replacingOccurrences(of: "Subject: ", with: "") ?? id
                return Outcome(result: AgentResult(status: .done, detail: subject), report: report)
            case .gmailDraft, .gmailSend:
                guard let to = a.attr("to"), to.contains("@") else { return failed(tr("ไม่มีอีเมลผู้รับ")) }
                let subject = a.attr("subject") ?? ""
                let body = a.trimmedBody ?? ""
                let detail = "\(to) · " + (subject.isEmpty ? String(body.prefix(50)) : subject)
                let send = a.kind == .gmailSend
                if send && !confirmed {
                    return Outcome(result: AgentResult(status: .ready, detail: detail + " · " + tr("รอคุณกดอนุญาต")))
                }
                let report = try await g.gmailCompose(to: to, subject: subject, body: body, send: send)
                return Outcome(result: AgentResult(status: .done, detail: detail), report: report)
            case .driveSearch:
                let query = a.attr("query") ?? a.trimmedBody ?? ""
                let report = try await g.driveSearch(query)
                return Outcome(result: AgentResult(status: .done, detail: query.isEmpty ? tr("ไฟล์ล่าสุด") : query), report: report)
            case .driveRead:
                guard let id = a.attr("id") else { return failed(tr("ไม่ได้ระบุไฟล์ที่จะอ่าน")) }
                let report = try await g.driveRead(id)
                let name = report.components(separatedBy: "\n").first?.replacingOccurrences(of: "File: ", with: "") ?? id
                return Outcome(result: AgentResult(status: .done, detail: name), report: report)
            case .driveCreate:
                let title = a.attr("title") ?? "Clay"
                let report = try await g.driveCreateDoc(title: title, text: a.trimmedBody ?? "")
                return Outcome(result: AgentResult(status: .done, detail: title), report: report)
            default:
                return failed(tr("ไม่รู้จักคำสั่งนี้"))
            }
        } catch {
            return failed(error.localizedDescription)
        }
    }

    // MARK: Code

    private func generateImage(_ a: AgentAction, settings: AppSettings) async -> Outcome {
        guard ImageGenerator.isEnabled else { return failed(tr("ปิดการสร้างรูปภาพอยู่ เปิดได้ที่ ตั้งค่า → สร้างรูปภาพ")) }
        guard let prompt = a.trimmedBody ?? a.attr("prompt") else { return failed(tr("ไม่มีคำอธิบายรูป")) }
        do {
            let img = try await ImageGenerator.generate(prompt: prompt, size: .from(a.attr("size")), geminiKey: settings.apiKey(for: .gemini))
            var result = AgentResult(status: .done, detail: ImageGenerator.provider.label)
            result.images = [img]
            return Outcome(result: result)
        } catch {
            return Outcome(result: AgentResult(status: .failed, detail: error.localizedDescription))
        }
    }

    private func editImage(_ a: AgentAction, settings: AppSettings, key: String) async -> Outcome {
        guard ImageGenerator.isEnabled else { return failed(tr("ปิดการสร้างรูปภาพอยู่ เปิดได้ที่ ตั้งค่า → สร้างรูปภาพ")) }
        guard let instruction = a.trimmedBody ?? a.attr("prompt") else { return failed(tr("ไม่มีคำสั่งแก้รูป")) }
        let messageID = UUID(uuidString: String(key.split(separator: "#").first ?? "")) ?? UUID()
        let images = imageFinder?(messageID) ?? []
        // ref="1" = the newest picture, "2" = the one before it…
        let pick = max(0, (Int(a.attr("ref") ?? "1") ?? 1) - 1)
        guard !images.isEmpty, let source = images.indices.contains(pick) ? images[pick] : images.first,
              let data = ImageStore.data(for: source) else {
            return failed(tr("ไม่พบรูปที่จะแก้ แนบรูปมาพร้อมข้อความก่อน"))
        }
        do {
            let (img, via) = try await ImageGenerator.edit(imageData: data, instruction: instruction, geminiKey: settings.apiKey(for: .gemini))
            var result = AgentResult(status: .done, detail: via)
            result.images = [img]
            return Outcome(result: result)
        } catch {
            return Outcome(result: AgentResult(status: .failed, detail: error.localizedDescription))
        }
    }

    private func runCode(_ a: AgentAction) async -> Outcome {
        guard let code = a.trimmedBody else { return failed(tr("ไม่มีโค้ดให้รัน")) }
        let language = CodeLanguage(tag: a.attr("language") ?? "python") ?? .python
        let r = await CodeRunner.shared.run(code, language: language)
        let detail: String
        if let e = r.error {
            let last = e.split(separator: "\n").last.map(String.init) ?? e
            detail = String(last.prefix(150))
        } else {
            detail = language.label + String(format: " · %.1fs", r.duration)
        }
        var result = AgentResult(status: r.error == nil ? .done : .failed, detail: detail)
        result.images = r.images.compactMap { $0.pngData().flatMap { ImageStore.save(imageData: $0) } }
        return Outcome(result: result, report: "\(language.label) run:\n" + r.report)
    }

    // MARK: Connectors (MCP)

    private func mcp(_ a: AgentAction, confirmed: Bool) async -> Outcome {
        let manager = ConnectorManager.shared
        guard let serverName = a.attr("server"), let connector = manager.connector(named: serverName) else {
            return failed(trf("ยังไม่ได้เชื่อมต่อ %@", a.attr("server") ?? "?"))
        }
        guard let toolName = a.attr("tool") else { return failed(tr("ไม่ได้ระบุเครื่องมือ")) }
        var arguments: [String: Any] = [:]
        if let body = a.trimmedBody {
            guard let data = body.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                return failed(tr("ข้อมูลที่ส่งให้เครื่องมือไม่ใช่ JSON ที่ถูกต้อง"))
            }
            arguments = obj
        }
        let tool = connector.tools.first { $0.name == toolName }
        let label = "\(connector.name) · \(toolName)"
        // Tools that may change data wait for a tap, unless the user turned that off.
        if !confirmed && connector.askBeforeChanges && !(tool?.readOnly ?? false) {
            return Outcome(result: AgentResult(status: .ready, detail: label + " · " + tr("รอคุณกดอนุญาต")),
                           report: nil)
        }
        do {
            let output = try await manager.callTool(connector, tool: toolName, arguments: arguments)
            let trimmed = output.text.count > 8000 ? String(output.text.prefix(8000)) + "\n…(truncated)" : output.text
            let report = "\(label) result" + (output.isError ? " (error)" : "") + ":\n" + (trimmed.isEmpty ? "(empty)" : trimmed)
            return Outcome(result: AgentResult(status: output.isError ? .failed : .done,
                                               detail: output.isError ? String(output.text.prefix(150)) : label),
                           report: report)
        } catch {
            return failed("\(label): \(error.localizedDescription)")
        }
    }

    // MARK: Browser

    private func browser(_ a: AgentAction, settings: AppSettings, key: String) async -> Outcome {
        guard settings.browserEnabled else { return failed(tr("เบราว์เซอร์ของ Agent ปิดอยู่ เปิดได้ที่ ตั้งค่า → ความสามารถ → Agent")) }
        guard let task = a.trimmedBody ?? a.attr("task") else { return failed(tr("ไม่ได้บอกว่าจะให้ทำอะไรในเว็บ")) }
        let run = await BrowserAgent.shared.run(task: task, startURL: a.attr("url"), key: key, settings: settings)
        let url = BrowserAgent.shared.webView.url?.absoluteString ?? ""
        let report = "Browser task: \(task)\nOutcome: \(run.ok ? "finished" : "not finished")\nFinal page: \(url)\nResult:\n\(run.summary)"
        let detail = run.ok ? trf("เสร็จแล้ว · %@ ขั้น", run.steps.count) : (run.summary.count > 120 ? String(run.summary.prefix(120)) + "…" : run.summary)
        var result = AgentResult(status: run.ok ? .done : .failed, detail: detail)
        result.steps = run.steps
        return Outcome(result: result, report: report)
    }

    // MARK: Permissions

    private func failed(_ detail: String, settings: Bool = false) -> Outcome {
        Outcome(result: AgentResult(status: .failed, detail: detail, needsSettings: settings),
                report: "Failed: \(detail)")
    }

    private func calendarAccess() async -> Bool {
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess { return true }
        return (try? await events.requestFullAccessToEvents()) ?? false
    }

    private func reminderAccess() async -> Bool {
        if EKEventStore.authorizationStatus(for: .reminder) == .fullAccess { return true }
        return (try? await events.requestFullAccessToReminders()) ?? false
    }

    private func contactsAccess() async -> Bool {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized: return true
        case .notDetermined: return (try? await contacts.requestAccess(for: .contacts)) ?? false
        default:
            // iOS 18 "limited" access still lets us search the contacts the user shared.
            return CNContactStore.authorizationStatus(for: .contacts).rawValue == 4
        }
    }

    private func notificationAccess() async -> Bool {
        AgentNotifications.shared.install()
        let center = UNUserNotificationCenter.current()
        let current = await center.notificationSettings()
        if current.authorizationStatus == .authorized || current.authorizationStatus == .provisional { return true }
        return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    // MARK: Calendar

    private func calendarRead(_ a: AgentAction) async -> Outcome {
        guard await calendarAccess() else {
            return failed(tr("ไม่ได้รับอนุญาตให้ใช้ปฏิทิน เปิดได้ที่ ตั้งค่า → Clay"), settings: true)
        }
        let start = AgentDates.parse(a.attr("from")).map { AgentDates.startOfDay($0.date) } ?? AgentDates.startOfDay(Date())
        var end = AgentDates.parse(a.attr("to")).map { AgentDates.endOfDay($0.date) }
            ?? AgentDates.endOfDay(AgentDates.adding(DateComponents(day: 6), to: start))
        if end < start { end = AgentDates.endOfDay(start) }

        let predicate = events.predicateForEvents(withStart: start, end: end, calendars: nil)
        let found = events.events(matching: predicate).sorted { $0.startDate < $1.startDate }
        let shown = found.prefix(60)
        var lines = ["Calendar events from \(AgentDates.machine(start, allDay: true)) to \(AgentDates.machine(end, allDay: true)):"]
        if shown.isEmpty { lines.append("(no events)") }
        for e in shown {
            var line = "- "
            if e.isAllDay {
                line += AgentDates.machine(e.startDate, allDay: true) + " (all day)"
            } else {
                line += AgentDates.machine(e.startDate) + "–" + AgentDates.displayTimeMachine(e.endDate)
            }
            line += ": " + (e.title ?? "(no title)")
            if let loc = e.location, !loc.isEmpty { line += " @ \(loc)" }
            if let cal = e.calendar?.title { line += " [\(cal)]" }
            lines.append(line)
        }
        if found.count > shown.count { lines.append("…and \(found.count - shown.count) more") }
        return Outcome(result: AgentResult(status: .done, detail: trf("พบ %@ นัด", found.count)),
                       report: lines.joined(separator: "\n"))
    }

    private func calendarCreate(_ a: AgentAction) async -> Outcome {
        guard let title = a.attr("title") else { return failed(tr("ไม่มีชื่อนัด")) }
        guard let start = AgentDates.parse(a.attr("start") ?? a.attr("date")) else { return failed(tr("ไม่เข้าใจวันเวลา")) }
        guard await calendarAccess() else {
            return failed(tr("ไม่ได้รับอนุญาตให้ใช้ปฏิทิน เปิดได้ที่ ตั้งค่า → Clay"), settings: true)
        }
        let allDay = start.allDay || a.attr("allday")?.lowercased() == "true"
        let event = EKEvent(eventStore: events)
        event.title = title
        event.isAllDay = allDay
        event.startDate = start.date
        var end = AgentDates.parse(a.attr("end"))?.date
            ?? (allDay ? start.date : AgentDates.adding(DateComponents(hour: 1), to: start.date))
        if end < start.date { end = AgentDates.adding(DateComponents(hour: 1), to: start.date) }
        event.endDate = end
        event.location = a.attr("location")
        event.notes = a.trimmedBody
        if let minutes = a.attr("alert").flatMap({ Double($0) }) {
            event.addAlarm(EKAlarm(relativeOffset: -minutes * 60))
        }
        guard let calendar = events.defaultCalendarForNewEvents else { return failed(tr("ไม่พบปฏิทินในเครื่อง")) }
        event.calendar = calendar
        do {
            try events.save(event, span: .thisEvent, commit: true)
        } catch {
            return failed(error.localizedDescription)
        }
        var detail = "\(title) · " + AgentDates.display(start.date, allDay: allDay)
        if !allDay { detail += "–" + AgentDates.displayTime(end) }
        return Outcome(result: AgentResult(status: .done, detail: detail, undoID: event.eventIdentifier))
    }

    // MARK: Reminders

    private func reminderRead() async -> Outcome {
        guard await reminderAccess() else {
            return failed(tr("ไม่ได้รับอนุญาตให้ใช้เตือนความจำ เปิดได้ที่ ตั้งค่า → Clay"), settings: true)
        }
        let predicate = events.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let store = events
        let items: [EKReminder] = await withCheckedContinuation { cont in
            _ = store.fetchReminders(matching: predicate) { cont.resume(returning: $0 ?? []) }
        }
        let gregorian = Calendar(identifier: .gregorian)
        let sorted = items.sorted {
            let a = $0.dueDateComponents.flatMap { gregorian.date(from: $0) } ?? .distantFuture
            let b = $1.dueDateComponents.flatMap { gregorian.date(from: $0) } ?? .distantFuture
            return a < b
        }
        var lines = ["Open reminders:"]
        if sorted.isEmpty { lines.append("(none)") }
        for r in sorted.prefix(60) {
            var line = "- " + (r.title ?? "(no title)")
            if let comps = r.dueDateComponents, let due = gregorian.date(from: comps) {
                line += " (due \(AgentDates.machine(due, allDay: comps.hour == nil)))"
            }
            if let list = r.calendar?.title { line += " [\(list)]" }
            lines.append(line)
        }
        return Outcome(result: AgentResult(status: .done, detail: trf("พบ %@ รายการ", items.count)),
                       report: lines.joined(separator: "\n"))
    }

    private func reminderCreate(_ a: AgentAction) async -> Outcome {
        guard let title = a.attr("title") else { return failed(tr("ไม่มีชื่อรายการ")) }
        guard await reminderAccess() else {
            return failed(tr("ไม่ได้รับอนุญาตให้ใช้เตือนความจำ เปิดได้ที่ ตั้งค่า → Clay"), settings: true)
        }
        let reminder = EKReminder(eventStore: events)
        reminder.title = title
        reminder.notes = a.trimmedBody
        guard let list = events.defaultCalendarForNewReminders() else { return failed(tr("ไม่พบรายการเตือนความจำในเครื่อง")) }
        reminder.calendar = list
        var detail = title
        if let due = AgentDates.parse(a.attr("due") ?? a.attr("time")) {
            reminder.dueDateComponents = AgentDates.components(due.date, allDay: due.allDay)
            if !due.allDay { reminder.addAlarm(EKAlarm(absoluteDate: due.date)) }
            detail += " · " + AgentDates.display(due.date, allDay: due.allDay)
        }
        do {
            try events.save(reminder, commit: true)
        } catch {
            return failed(error.localizedDescription)
        }
        return Outcome(result: AgentResult(status: .done, detail: detail, undoID: reminder.calendarItemIdentifier))
    }

    // MARK: Contacts

    struct ContactMatch {
        let name: String
        let phones: [String]
        let emails: [String]
    }

    func findContacts(_ name: String) async -> [ContactMatch]? {
        guard await contactsAccess() else { return nil }
        let keys: [CNKeyDescriptor] = [
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
            CNContactNicknameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor,
        ]
        let store = contacts
        let query = name
        let found: [CNContact] = await Task.detached {
            var result = (try? store.unifiedContacts(matching: CNContact.predicateForContacts(matchingName: query), keysToFetch: keys)) ?? []
            if result.isEmpty {
                // Nicknames ("แม่", "Mom") aren't covered by name search: scan.
                let request = CNContactFetchRequest(keysToFetch: keys)
                let needle = query.lowercased()
                try? store.enumerateContacts(with: request) { contact, stop in
                    if contact.nickname.lowercased().contains(needle) {
                        result.append(contact)
                        if result.count >= 5 { stop.pointee = true }
                    }
                }
            }
            return result
        }.value
        return found.prefix(5).map { c in
            let full = CNContactFormatter.string(from: c, style: .fullName) ?? c.nickname
            return ContactMatch(
                name: full.isEmpty ? c.nickname : full,
                phones: c.phoneNumbers.map { $0.value.stringValue },
                emails: c.emailAddresses.map { $0.value as String })
        }
    }

    private func contactsFind(_ a: AgentAction) async -> Outcome {
        guard let name = a.attr("name") ?? a.trimmedBody else { return failed(tr("ไม่มีชื่อที่จะค้นหา")) }
        guard let matches = await findContacts(name) else {
            return failed(tr("ไม่ได้รับอนุญาตให้ใช้รายชื่อ เปิดได้ที่ ตั้งค่า → Clay"), settings: true)
        }
        var lines = ["Contacts matching \"\(name)\":"]
        if matches.isEmpty { lines.append("(no match)") }
        for m in matches {
            var line = "- \(m.name)"
            if !m.phones.isEmpty { line += " · phone: " + m.phones.joined(separator: ", ") }
            if !m.emails.isEmpty { line += " · e-mail: " + m.emails.joined(separator: ", ") }
            lines.append(line)
        }
        return Outcome(result: AgentResult(status: .done, detail: trf("พบ %@ รายชื่อ", matches.count)),
                       report: lines.joined(separator: "\n"))
    }

    /// A phone number or address as written, or the first one of a matching contact.
    private func resolve(_ to: String, email: Bool) async -> (value: String, name: String)? {
        if email, to.contains("@") { return (to, to) }
        let digits = to.filter { $0.isNumber || $0 == "+" }
        if !email, digits.count >= 3, digits.count * 2 >= to.filter({ !$0.isWhitespace }).count {
            return (digits, to)
        }
        guard let matches = await findContacts(to), let first = matches.first(where: { email ? !$0.emails.isEmpty : !$0.phones.isEmpty }) else {
            return nil
        }
        return (email ? first.emails[0] : first.phones[0], first.name)
    }

    // MARK: Alarms & timers

    private func schedule(title: String, body: String, trigger: UNNotificationTrigger) async -> String? {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        let id = "clay-" + UUID().uuidString
        do {
            try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            return id
        } catch {
            return nil
        }
    }

    private func alarm(_ a: AgentAction) async -> Outcome {
        guard let when = AgentDates.parse(a.attr("time") ?? a.attr("at")), when.date > Date() else {
            return failed(tr("ไม่เข้าใจเวลาที่จะปลุก"))
        }
        guard await notificationAccess() else {
            return failed(tr("ไม่ได้รับอนุญาตให้แจ้งเตือน เปิดได้ที่ ตั้งค่า → Clay"), settings: true)
        }
        let label = a.attr("label") ?? tr("ปลุก")
        let comps = AgentDates.components(when.date, allDay: false)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        guard let id = await schedule(title: "⏰ " + label, body: AgentDates.display(when.date), trigger: trigger) else {
            return failed(tr("ตั้งปลุกไม่สำเร็จ"))
        }
        LiveActivityManager.shared.startTimer(id: id, title: label, end: when.date, isAlarm: true)
        return Outcome(result: AgentResult(status: .done, detail: "\(label) · " + AgentDates.display(when.date), undoID: id))
    }

    private func timer(_ a: AgentAction) async -> Outcome {
        var seconds = 0.0
        if let s = a.attr("seconds").flatMap({ Double($0) }) { seconds += s }
        if let m = a.attr("minutes").flatMap({ Double($0) }) { seconds += m * 60 }
        if let h = a.attr("hours").flatMap({ Double($0) }) { seconds += h * 3600 }
        guard seconds >= 1 else { return failed(tr("ไม่เข้าใจระยะเวลา")) }
        guard await notificationAccess() else {
            return failed(tr("ไม่ได้รับอนุญาตให้แจ้งเตือน เปิดได้ที่ ตั้งค่า → Clay"), settings: true)
        }
        let label = a.attr("label") ?? tr("หมดเวลาแล้ว")
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
        guard let id = await schedule(title: "⏱️ " + label, body: tr("ครบเวลาที่ตั้งไว้"), trigger: trigger) else {
            return failed(tr("ตั้งเวลาไม่สำเร็จ"))
        }
        let end = Date().addingTimeInterval(seconds)
        LiveActivityManager.shared.startTimer(id: id, title: label, end: end, isAlarm: false)
        return Outcome(result: AgentResult(status: .done, detail: "\(Self.duration(seconds)) · " + trf("ถึง %@", AgentDates.displayTime(end)), undoID: id))
    }

    static func duration(_ seconds: Double) -> String {
        let f = DateComponentsFormatter()
        f.allowedUnits = [.hour, .minute, .second]
        f.unitsStyle = .short
        var cal = Calendar.current
        cal.locale = L10n.language.locale
        f.calendar = cal
        return f.string(from: seconds) ?? "\(Int(seconds))s"
    }

    // MARK: Opening other apps

    private func open(_ url: URL, universalOnly: Bool = false) async -> Bool {
        await UIApplication.shared.open(url, options: universalOnly ? [.universalLinksOnly: true] : [:])
    }

    /// Opens now if allowed, otherwise waits for a tap.
    private func openOrWait(_ urls: [(URL, Bool)], label: String, detail: String, allowOpen: Bool) async -> Outcome {
        guard allowOpen else {
            return Outcome(result: AgentResult(status: .ready, detail: detail))
        }
        for target in urls {
            if await open(target.0, universalOnly: target.1) {
                return Outcome(result: AgentResult(status: .done, detail: detail), opened: true)
            }
        }
        return failed(trf("เปิด %@ ไม่ได้ (อาจยังไม่ได้ติดตั้งแอปนี้)", label))
    }

    private func q(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? s
    }

    private func maps(_ a: AgentAction, settings: AppSettings, allowOpen: Bool) async -> Outcome {
        let useApple = settings.mapsApp == "apple"
        let mode = (a.attr("mode") ?? "driving").lowercased()

        if let query = a.attr("query"), a.attr("destination") == nil {
            let google = URL(string: "https://www.google.com/maps/search/?api=1&query=\(q(query))")!
            let apple = URL(string: "maps://?q=\(q(query))")!
            let urls: [(URL, Bool)] = useApple ? [(apple, false)] : [(google, true), (apple, false)]
            return await openOrWait(urls, label: useApple ? "Apple Maps" : "Google Maps",
                                    detail: trf("ค้นหา \"%@\"", query), allowOpen: allowOpen)
        }

        guard let destination = a.attr("destination") ?? a.attr("to") ?? a.trimmedBody else {
            return failed(tr("ไม่มีปลายทาง"))
        }
        let origin = a.attr("origin") ?? a.attr("from")
        let navigate = (a.attr("navigate") ?? "true").lowercased() != "false"

        let googleMode: String
        switch mode {
        case "walking", "walk": googleMode = "walking"
        case "transit", "bus", "train": googleMode = "transit"
        case "bicycling", "bike", "cycling": googleMode = "bicycling"
        case "motorcycle", "two-wheeler", "motorbike": googleMode = "two-wheeler"
        default: googleMode = "driving"
        }
        var google = "https://www.google.com/maps/dir/?api=1&destination=\(q(destination))&travelmode=\(googleMode)"
        if let origin = origin { google += "&origin=\(q(origin))" }
        if navigate && origin == nil { google += "&dir_action=navigate" }

        let appleFlag: String
        switch googleMode {
        case "walking": appleFlag = "w"
        case "transit": appleFlag = "r"
        default: appleFlag = "d"
        }
        var apple = "maps://?daddr=\(q(destination))&dirflg=\(appleFlag)"
        if let origin = origin { apple += "&saddr=\(q(origin))" }

        var urls: [(URL, Bool)] = []
        if !useApple, let g = URL(string: google) { urls.append((g, true)) }
        if let ap = URL(string: apple) { urls.append((ap, false)) }

        var detail = destination
        if let origin = origin { detail = "\(origin) → \(destination)" }
        return await openOrWait(urls, label: useApple ? "Apple Maps" : "Google Maps", detail: detail, allowOpen: allowOpen)
    }

    private static let appSchemes: [String: (name: String, url: String)] = [
        "line": ("LINE", "line://"),
        "instagram": ("Instagram", "instagram://app"),
        "facebook": ("Facebook", "fb://"),
        "messenger": ("Messenger", "fb-messenger://"),
        "tiktok": ("TikTok", "snssdk1233://"),
        "x": ("X", "twitter://"),
        "twitter": ("X", "twitter://"),
        "whatsapp": ("WhatsApp", "whatsapp://"),
        "gmail": ("Gmail", "googlegmail://"),
        "chrome": ("Chrome", "googlechrome://"),
        "photos": ("Photos", "photos-redirect://"),
        "notes": ("Notes", "mobilenotes://"),
        "calendar": ("Calendar", "calshow://"),
        "reminders": ("Reminders", "x-apple-reminderkit://"),
        "mail": ("Mail", "message://"),
        "shortcuts": ("Shortcuts", "shortcuts://"),
        "youtube": ("YouTube", "youtube://"),
        "spotify": ("Spotify", "spotify://"),
        "applemusic": ("Apple Music", "music://"),
        "music": ("Apple Music", "music://"),
        "googlemaps": ("Google Maps", "comgooglemaps://"),
        "maps": ("Apple Maps", "maps://"),
    ]

    private func openApp(_ a: AgentAction, allowOpen: Bool) async -> Outcome {
        if let raw = a.attr("url"), let url = URL(string: raw), ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            return await openOrWait([(url, false)], label: url.host ?? raw, detail: url.host ?? raw, allowOpen: allowOpen)
        }
        let app = (a.attr("app") ?? "").lowercased().replacingOccurrences(of: " ", with: "")
        let query = a.attr("query")

        if app == "settings" {
            guard let url = URL(string: UIApplication.openSettingsURLString) else { return failed(tr("เปิดไม่ได้")) }
            return await openOrWait([(url, false)], label: tr("ตั้งค่า"), detail: tr("ตั้งค่าของ Clay"), allowOpen: allowOpen)
        }
        if let query = query {
            switch app {
            case "youtube":
                let urls: [(URL, Bool)] = [
                    (URL(string: "youtube://results?search_query=\(q(query))")!, false),
                    (URL(string: "https://www.youtube.com/results?search_query=\(q(query))")!, false),
                ]
                return await openOrWait(urls, label: "YouTube", detail: "YouTube · \(query)", allowOpen: allowOpen)
            case "spotify":
                let urls: [(URL, Bool)] = [
                    (URL(string: "spotify:search:\(q(query))")!, false),
                    (URL(string: "https://open.spotify.com/search/\(q(query))")!, false),
                ]
                return await openOrWait(urls, label: "Spotify", detail: "Spotify · \(query)", allowOpen: allowOpen)
            case "applemusic", "music":
                let url = URL(string: "https://music.apple.com/search?term=\(q(query))")!
                return await openOrWait([(url, false)], label: "Apple Music", detail: "Apple Music · \(query)", allowOpen: allowOpen)
            default:
                break
            }
        }
        guard let entry = Self.appSchemes[app], let url = URL(string: entry.url) else {
            return failed(trf("Clay ยังเปิดแอป %@ ไม่ได้", a.attr("app") ?? "?"))
        }
        return await openOrWait([(url, false)], label: entry.name, detail: entry.name, allowOpen: allowOpen)
    }

    private func call(_ a: AgentAction, allowOpen: Bool) async -> Outcome {
        guard let to = a.attr("to") ?? a.attr("number") ?? a.attr("name") else { return failed(tr("ไม่รู้ว่าจะโทรหาใคร")) }
        guard let target = await resolve(to, email: false) else {
            return failed(trf("ไม่พบเบอร์ของ \"%@\" ในรายชื่อ", to))
        }
        let digits = target.value.filter { $0.isNumber || $0 == "+" }
        guard let url = URL(string: "tel:\(digits)") else { return failed(tr("เบอร์ไม่ถูกต้อง")) }
        let detail = target.name == target.value ? target.value : "\(target.name) · \(target.value)"
        return await openOrWait([(url, false)], label: tr("โทรศัพท์"), detail: detail, allowOpen: allowOpen)
    }

    private func message(_ a: AgentAction, allowOpen: Bool) async -> Outcome {
        let app = (a.attr("app") ?? "sms").lowercased()
        let text = a.trimmedBody ?? a.attr("text") ?? ""
        let to = a.attr("to")

        switch app {
        case "line":
            guard let url = URL(string: "https://line.me/R/share?text=\(q(text))") else { return failed(tr("เปิดไม่ได้")) }
            return await openOrWait([(url, false)], label: "LINE", detail: "LINE · " + Self.preview(text), allowOpen: allowOpen)

        case "whatsapp":
            var urls: [(URL, Bool)] = []
            if let to = to, let target = await resolve(to, email: false) {
                let digits = target.value.filter { $0.isNumber }
                if let u = URL(string: "https://wa.me/\(digits)?text=\(q(text))") { urls.append((u, false)) }
            }
            if let u = URL(string: "whatsapp://send?text=\(q(text))") { urls.append((u, false)) }
            return await openOrWait(urls, label: "WhatsApp", detail: "WhatsApp · " + Self.preview(text), allowOpen: allowOpen)

        case "email", "mail", "gmail":
            var recipients: [String] = []
            var who = ""
            if let to = to {
                guard let target = await resolve(to, email: true) else {
                    return failed(trf("ไม่พบอีเมลของ \"%@\" ในรายชื่อ", to))
                }
                recipients = [target.value]
                who = target.name
            }
            let subject = a.attr("subject") ?? ""
            let detail = (who.isEmpty ? "" : "\(who) · ") + (subject.isEmpty ? Self.preview(text) : subject)
            guard allowOpen else { return Outcome(result: AgentResult(status: .ready, detail: detail)) }
            if MFMailComposeViewController.canSendMail() {
                return Outcome(result: AgentResult(status: .done, detail: detail), opened: true,
                               compose: ComposeRequest(kind: .email, recipients: recipients, subject: subject, body: text))
            }
            let mailto = "mailto:\(recipients.joined(separator: ","))?subject=\(q(subject))&body=\(q(text))"
            guard let url = URL(string: mailto) else { return failed(tr("เปิดไม่ได้")) }
            return await openOrWait([(url, false)], label: tr("อีเมล"), detail: detail, allowOpen: true)

        default: // sms / imessage
            var recipients: [String] = []
            var who = ""
            if let to = to {
                guard let target = await resolve(to, email: false) else {
                    return failed(trf("ไม่พบเบอร์ของ \"%@\" ในรายชื่อ", to))
                }
                recipients = [target.value]
                who = target.name
            }
            let detail = (who.isEmpty ? "" : "\(who) · ") + Self.preview(text)
            guard allowOpen else { return Outcome(result: AgentResult(status: .ready, detail: detail)) }
            if MFMessageComposeViewController.canSendText() {
                return Outcome(result: AgentResult(status: .done, detail: detail), opened: true,
                               compose: ComposeRequest(kind: .sms, recipients: recipients, subject: "", body: text))
            }
            let sms = "sms:\(recipients.first ?? "")&body=\(q(text))"
            guard let url = URL(string: sms) else { return failed(tr("เปิดไม่ได้")) }
            return await openOrWait([(url, false)], label: tr("ข้อความ"), detail: detail, allowOpen: true)
        }
    }

    private func shortcut(_ a: AgentAction, allowOpen: Bool) async -> Outcome {
        guard let name = a.attr("name") else { return failed(tr("ไม่มีชื่อคำสั่งลัด")) }
        var link = "shortcuts://x-callback-url/run-shortcut?name=\(q(name))"
        if let input = a.trimmedBody ?? a.attr("input") {
            link += "&input=text&text=\(q(input))"
        }
        link += "&x-success=\(q("clay://back"))&x-cancel=\(q("clay://back"))&x-error=\(q("clay://back"))"
        guard let url = URL(string: link) else { return failed(tr("เปิดไม่ได้")) }
        return await openOrWait([(url, false)], label: "Shortcuts", detail: name, allowOpen: allowOpen)
    }

    private static func preview(_ text: String) -> String {
        let one = text.replacingOccurrences(of: "\n", with: " ")
        return one.count > 60 ? String(one.prefix(60)) + "…" : one
    }
}

extension AgentDates {
    static func displayTimeMachine(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "HH:mm"
        return f.string(from: d)
    }
}

extension CharacterSet {
    /// Characters that can stay as they are inside a URL query value.
    static let urlQueryValueAllowed: CharacterSet = {
        var set = CharacterSet.urlQueryAllowed
        set.remove(charactersIn: "&+=?#/:")
        return set
    }()
}

// MARK: - Notifications while Clay is open

final class AgentNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AgentNotifications()

    func install() {
        UNUserNotificationCenter.current().delegate = self
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }
}

// MARK: - Send sheets

struct MessageComposeView: UIViewControllerRepresentable {
    let request: ComposeRequest
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(dismiss: { dismiss() }) }

    func makeUIViewController(context: Context) -> UIViewController {
        switch request.kind {
        case .sms:
            let vc = MFMessageComposeViewController()
            vc.recipients = request.recipients
            vc.body = request.body
            vc.messageComposeDelegate = context.coordinator
            return vc
        case .email:
            let vc = MFMailComposeViewController()
            vc.setToRecipients(request.recipients)
            vc.setSubject(request.subject)
            vc.setMessageBody(request.body, isHTML: false)
            vc.mailComposeDelegate = context.coordinator
            return vc
        }
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}

    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate, MFMailComposeViewControllerDelegate {
        let dismiss: () -> Void
        init(dismiss: @escaping () -> Void) { self.dismiss = dismiss }

        func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
            dismiss()
        }

        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            dismiss()
        }
    }
}

// MARK: - Card

struct AgentActionCard: View {
    let action: AgentAction
    let result: AgentResult?
    let messageID: UUID
    let isStreaming: Bool
    @EnvironmentObject private var store: ChatStore
    @State private var working = false

    private var kind: AgentKind { action.kind }

    private var summary: String {
        if let detail = result?.detail, !detail.isEmpty { return detail }
        switch kind {
        case .calendarCreate, .reminderCreate:
            var s = action.attr("title") ?? ""
            if let d = AgentDates.parse(action.attr("start") ?? action.attr("due")) {
                s += " · " + AgentDates.display(d.date, allDay: d.allDay)
            }
            return s
        case .maps: return action.attr("destination") ?? action.attr("query") ?? ""
        case .open: return action.attr("query") ?? action.attr("app") ?? action.attr("url") ?? ""
        case .call: return action.attr("to") ?? ""
        case .message:
            return [action.attr("to"), action.trimmedBody].compactMap { $0 }.joined(separator: " · ")
        case .shortcut: return action.attr("name") ?? ""
        case .mcp: return [action.attr("server"), action.attr("tool")].compactMap { $0 }.joined(separator: " · ")
        case .gmailSearch, .driveSearch: return action.attr("query") ?? ""
        case .gmailDraft, .gmailSend: return [action.attr("to"), action.attr("subject")].compactMap { $0 }.joined(separator: " · ")
        case .driveCreate: return action.attr("title") ?? ""
        case .alarm: return [action.attr("label"), action.attr("time")].compactMap { $0 }.joined(separator: " · ")
        case .timer: return action.attr("label") ?? ""
        case .contactsFind: return action.attr("name") ?? ""
        case .calendarRead: return [action.attr("from"), action.attr("to")].compactMap { $0 }.joined(separator: " → ")
        default: return ""
        }
    }

    private var statusIcon: (String, Color)? {
        guard let r = result else { return nil }
        if r.undone { return ("arrow.uturn.backward.circle.fill", Theme.textTertiary) }
        switch r.status {
        case .done: return ("checkmark.circle.fill", .green)
        case .failed: return ("exclamationmark.circle.fill", .orange)
        case .ready: return nil
        }
    }

    var body: some View {
        if kind == .browser {
            BrowserActionCard(action: action, result: result, messageID: messageID, isStreaming: isStreaming)
        } else {
            standardCard
        }
    }

    private var isBusy: Bool {
        isStreaming || !action.isComplete || working || (result == nil && store.isRunningActions(messageID))
    }

    @ViewBuilder
    private var standardCard: some View {
        if (kind == .image || kind == .imageEdit) && isBusy && (result?.images ?? []).isEmpty {
            ImageSketchView(key: "\(messageID)#\(action.index)",
                            size: kind == .image ? ImageGenerator.Size.from(action.attr("size")) : ImageGenerator.Size(width: 1024, height: 1024),
                            editing: kind == .imageEdit)
                .transition(.opacity)
        } else {
            plainCard
        }
    }

    private var plainCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            standardRow
            if let images = result?.images, !images.isEmpty {
                ForEach(images) { att in
                    if let img = ImageStore.image(for: att) {
                        revealingImage(img)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .contextMenu {
                                ShareLink(item: Image(uiImage: img), preview: SharePreview(kind.title, image: Image(uiImage: img))) {
                                    Label(tr("แชร์หรือบันทึกรูป"), systemImage: "square.and.arrow.up")
                                }
                                Button {
                                    UIPasteboard.general.image = img
                                } label: {
                                    Label(tr("คัดลอกรูป"), systemImage: "doc.on.doc")
                                }
                            }
                    }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.composer))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.composerBorder, lineWidth: 0.5))
        .animation(Theme.quick, value: result)
    }

    /// A picture that was just made (we showed the sketch) develops out of the dot grid once.
    @ViewBuilder
    private func revealingImage(_ img: UIImage) -> some View {
        let key = "\(messageID)#\(action.index)"
        if (kind == .image || kind == .imageEdit) && ImageSketchView.starts[key] != nil && !ImageSketchView.revealed.contains(key) {
            DotRevealImage(image: img)
                .onAppear {
                    SoundFX.shared.play(.image)
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_600_000_000)
                        ImageSketchView.revealed.insert(key)
                    }
                }
        } else {
            Image(uiImage: img)
                .resizable()
                .scaledToFit()
        }
    }

    private var standardRow: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: kind.icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.accent.opacity(0.12)))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(kind.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                    if let status = statusIcon {
                        Image(systemName: status.0)
                            .font(.system(size: 13))
                            .foregroundStyle(status.1)
                    }
                }
                if !summary.isEmpty {
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(result?.status == .failed ? Color.orange : Theme.textSecondary)
                        .lineLimit(3)
                        .strikethrough(result?.undone == true)
                }
            }
            Spacer(minLength: 4)
            trailing
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if isBusy {
            ProgressView().controlSize(.small)
        } else if let r = result {
            if r.status == .failed && r.needsSettings {
                pill(tr("ตั้งค่า")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            } else if r.status == .failed {
                pill(tr("ลองใหม่")) { perform() }
            } else if r.status == .ready || (r.status == .done && kind.opensApp) {
                pill(r.status == .ready ? ((kind == .mcp || kind == .gmailSend) ? tr("อนุญาต") : tr("เปิด")) : tr("เปิดอีกครั้ง"),
                     primary: r.status == .ready) { perform() }
            } else if kind.canUndo && r.undoID != nil && !r.undone {
                pill(tr("เลิกทำ")) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    store.undoAction(messageID: messageID, index: action.index)
                }
            }
        } else if !kind.isRead {
            pill(tr("ทำเลย"), primary: true) { perform() }
        }
    }

    private func pill(_ title: String, primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(primary ? Color.white : Theme.textPrimary)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Capsule().fill(primary ? Theme.accent : Theme.background))
        }
        .buttonStyle(.pressable)
    }

    private func perform() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        working = true
        Task { @MainActor in
            await store.performAction(messageID: messageID, index: action.index)
            working = false
        }
    }
}

// MARK: - Settings

struct AgentSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var newShortcut = ""
    @State private var statuses: [String: String] = [:]
    @State private var cleared = false
    @AppStorage("liveActivitiesEnabled") private var liveActivities = true
    @AppStorage("keepAliveEnabled") private var keepAlive = true

    var body: some View {
        SettingsPage(title: "Agent") {
            Section {
                Toggle(isOn: $settings.agentEnabled) {
                    SettingLabel(title: "Agent", detail: tr("ให้ Clay จัดการปฏิทิน เตือนความจำ เปิดแอป นำทาง โทร และส่งข้อความตามที่คุณสั่ง"), icon: "sparkles")
                }
                if settings.agentEnabled {
                    Toggle(isOn: $settings.agentAutoOpen) {
                        SettingLabel(title: tr("เปิดแอปให้อัตโนมัติ"), detail: tr("ปิดไว้ถ้าอยากกดปุ่ม \"เปิด\" เองทุกครั้ง"), icon: "arrow.up.forward.app")
                    }
                    Toggle(isOn: $settings.browserEnabled) {
                        SettingLabel(title: tr("เบราว์เซอร์"), detail: tr("ให้ AI ใช้เว็บไซต์แทนคุณ: ค้นหา กด อ่าน และกรอกฟอร์ม (ใช้โควตามากกว่าปกติ)"), icon: "globe")
                    }
                    Toggle(isOn: $liveActivities) {
                        SettingLabel(title: "Live Activities", detail: tr("แสดงการจับเวลา งานในเบราว์เซอร์ และคำตอบที่ยังพิมพ์ไม่เสร็จ บนหน้าล็อกและ Dynamic Island"), icon: "platter.filled.top.iphone")
                    }
                    Toggle(isOn: $keepAlive) {
                        SettingLabel(title: tr("ทำงานต่อเบื้องหลัง"), detail: tr("ออกจากแอปหรือล็อกจอได้ Clay ยังตอบ ใช้เบราว์เซอร์ และทำงาน Code ต่อจนเสร็จ (เปิดเสียงเงียบเฉพาะตอนที่มีงานค้าง ใช้แบตเพิ่มเล็กน้อย เพลงที่ฟังอยู่ไม่หยุด)"), icon: "moon.zzz")
                    }
                    Toggle(isOn: $settings.locationEnabled) {
                        SettingLabel(title: tr("ใช้ตำแหน่งของคุณ"), detail: tr("ตอบคำถาม \"แถวนี้\" อากาศ และเส้นทางได้ตรงที่ที่คุณอยู่ ขอตำแหน่งเฉพาะตอนที่คำถามต้องใช้"), icon: "location")
                    }
                    Picker(selection: $settings.mapsApp) {
                        Text("Google Maps").tag("google")
                        Text("Apple Maps").tag("apple")
                    } label: {
                        SettingLabel(title: tr("แอปแผนที่"), detail: settings.mapsApp == "apple" ? "Apple Maps" : "Google Maps", icon: "map")
                    }
                }
            } footer: {
                Text(tr("Clay ทำได้เฉพาะสิ่งที่ iPhone อนุญาต: กดปุ่มในแอปอื่นหรือส่งข้อความแทนคุณไม่ได้ คุณจะเป็นคนกดส่งเองเสมอ"))
            }

            if settings.agentEnabled {
                Section {
                    ForEach(settings.agentShortcuts, id: \.self) { name in
                        Label(name, systemImage: "square.stack.3d.up")
                    }
                    .onDelete { offsets in settings.agentShortcuts.remove(atOffsets: offsets) }
                    HStack {
                        TextField(tr("ชื่อคำสั่งลัด เช่น ปิดเครื่อง"), text: $newShortcut)
                            .onSubmit(addShortcut)
                        Button(tr("เพิ่ม"), action: addShortcut)
                            .disabled(newShortcut.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } header: {
                    Text(tr("คำสั่งลัดของฉัน"))
                } footer: {
                    Text(tr("สร้างคำสั่งลัดในแอปคำสั่งลัด (Shortcuts) แล้วใส่ชื่อให้ตรงกันที่นี่ Clay จะสั่งให้ทำงานได้ เช่น ปิดเครื่อง เปิด/ปิด Wi-Fi ปรับความสว่าง หรือตั้งนาฬิกาปลุกจริงของ iPhone"))
                }

                if settings.browserEnabled {
                    Section {
                        Button {
                            BrowserAgent.shared.show(expanded: true)
                        } label: {
                            Label(tr("เปิดเบราว์เซอร์"), systemImage: "safari")
                        }
                        Button(role: .destructive) {
                            WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                                                    modifiedSince: .distantPast) {}
                            cleared = true
                        } label: {
                            Label(cleared ? tr("ล้างแล้ว") : tr("ล้างข้อมูลเบราว์เซอร์ (ออกจากระบบทุกเว็บ)"), systemImage: "trash")
                        }
                        .disabled(cleared)
                    } header: {
                        Text(tr("เบราว์เซอร์"))
                    } footer: {
                        Text(tr("AI จะหยุดให้คุณทำเองเมื่อเจอ CAPTCHA การล็อกอิน รหัส OTP หรือการจ่ายเงิน และถามก่อนกดซื้อ จอง หรือส่งทุกครั้ง การล็อกอินในเบราว์เซอร์นี้แยกจาก Safari"))
                    }
                }

                Section {
                    Text(tr("1. เปิดแอปคำสั่งลัด → สร้างคำสั่งลัดใหม่\n2. แตะ ⓘ แล้วเปิด \"แสดงในแผ่นงานแชร์\"\n3. เพิ่มการทำงาน \"Ask Clay\" แล้วใส่ \"อินพุตคำสั่งลัด\" ในช่อง Question (พิมพ์นำหน้าได้ เช่น สรุปให้หน่อย:)\n4. ในแอปไหนก็ได้ กดแชร์ → เลือกคำสั่งลัดนี้ แล้ว Clay จะเปิดพร้อมเนื้อหานั้น"))
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                } header: {
                    Text(tr("แชร์จากแอปอื่นมาที่ Clay"))
                } footer: {
                    Text(tr("หรือคัดลอกลิงก์/ข้อความ แล้วกลับมาที่ Clay จะมีปุ่มวางให้เหนือช่องพิมพ์"))
                }

                Section {
                    permissionRow(tr("ปฏิทิน"), icon: "calendar", key: "calendar")
                    permissionRow(tr("เตือนความจำ"), icon: "checklist", key: "reminders")
                    permissionRow(tr("รายชื่อ"), icon: "person.crop.circle", key: "contacts")
                    permissionRow(tr("การแจ้งเตือน"), icon: "bell", key: "notifications")
                    permissionRow(tr("ตำแหน่ง"), icon: "location", key: "location")
                } header: {
                    Text(tr("สิทธิ์การเข้าถึง"))
                } footer: {
                    Text(tr("Clay จะขอสิทธิ์ตอนใช้ครั้งแรก เปลี่ยนได้ที่ ตั้งค่า → Clay"))
                }
            }
        }
        .task { await refresh() }
    }

    private func addShortcut() {
        let name = newShortcut.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !settings.agentShortcuts.contains(name) else { return }
        settings.agentShortcuts.append(name)
        newShortcut = ""
    }

    private func permissionRow(_ title: String, icon: String, key: String) -> some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            Text(statuses[key] ?? "–")
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    private func refresh() async {
        func ek(_ status: EKAuthorizationStatus) -> String {
            switch status {
            case .fullAccess: return tr("อนุญาตแล้ว")
            case .writeOnly: return tr("เพิ่มได้อย่างเดียว")
            case .notDetermined: return tr("ยังไม่ได้ถาม")
            default: return tr("ไม่อนุญาต")
            }
        }
        statuses["calendar"] = ek(EKEventStore.authorizationStatus(for: .event))
        statuses["reminders"] = ek(EKEventStore.authorizationStatus(for: .reminder))
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized: statuses["contacts"] = tr("อนุญาตแล้ว")
        case .notDetermined: statuses["contacts"] = tr("ยังไม่ได้ถาม")
        default:
            statuses["contacts"] = CNContactStore.authorizationStatus(for: .contacts).rawValue == 4 ? tr("บางรายชื่อ") : tr("ไม่อนุญาต")
        }
        statuses["location"] = LocationProvider.shared.statusText
        let n = await UNUserNotificationCenter.current().notificationSettings()
        switch n.authorizationStatus {
        case .authorized, .provisional, .ephemeral: statuses["notifications"] = tr("อนุญาตแล้ว")
        case .notDetermined: statuses["notifications"] = tr("ยังไม่ได้ถาม")
        default: statuses["notifications"] = tr("ไม่อนุญาต")
        }
    }
}


// MARK: - Browser card

struct BrowserActionCard: View {
    let action: AgentAction
    let result: AgentResult?
    let messageID: UUID
    let isStreaming: Bool
    @EnvironmentObject private var store: ChatStore
    @ObservedObject private var browser = BrowserAgent.shared
    @State private var working = false

    private var key: String { "\(messageID.uuidString)#\(action.index)" }
    private var isLive: Bool { browser.activeKey == key }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "globe")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.accent.opacity(0.12)))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(tr("ใช้เบราว์เซอร์"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                        if let r = result, !isLive {
                            Image(systemName: r.status == .done ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(r.status == .done ? Color.green : Color.orange)
                        }
                    }
                    Text(isLive ? browser.status : (action.trimmedBody ?? ""))
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                trailing
            }

            let steps = isLive ? browser.steps : (result?.steps ?? [])
            if !steps.isEmpty {
                BrowserStepsView(steps: steps, live: isLive)
            }
            if let r = result, r.status == .failed, !isLive, !r.detail.isEmpty {
                Text(r.detail)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .lineLimit(3)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.composer))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.composerBorder, lineWidth: 0.5))
        .animation(Theme.quick, value: browser.steps.count)
    }

    @ViewBuilder
    private var trailing: some View {
        if isStreaming || !action.isComplete || working {
            ProgressView().controlSize(.small)
        } else if isLive {
            Button {
                browser.show(expanded: true)
            } label: {
                Text(tr("ดู"))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Capsule().fill(Theme.accent))
            }
            .buttonStyle(.pressable)
        } else if result == nil && store.isRunningActions(messageID) {
            ProgressView().controlSize(.small)
        } else {
            Menu {
                Button {
                    browser.show(expanded: true)
                } label: {
                    Label(tr("เปิดเบราว์เซอร์"), systemImage: "safari")
                }
                if !browser.isRunning {
                    Button {
                        working = true
                        Task { @MainActor in
                            await store.performAction(messageID: messageID, index: action.index)
                            working = false
                        }
                    } label: {
                        Label(tr("ทำอีกครั้ง"), systemImage: "arrow.clockwise")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Theme.background))
            }
        }
    }
}


// MARK: - Image generation placeholder (ChatGPT-style "sketching" dot grid)

struct ImageSketchView: View {
    let key: String
    let size: ImageGenerator.Size
    var editing = false

    /// Keeps the start time when the row scrolls off and back on.
    @MainActor static var starts: [String: Date] = [:]
    /// Pictures that already played their reveal effect.
    @MainActor static var revealed: Set<String> = []
    @State private var start = Date()

    private let dotBlue = Color(red: 0.36, green: 0.52, blue: 1.0)

    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSince(start)
            // Pollinations gives no real progress: ease toward 95% and let the real image finish it.
            let progress = min(0.95, 0.95 * (1 - exp(-t / 14)))
            VStack(alignment: .leading, spacing: 14) {
                Text(caption(progress))
                    .font(.system(size: 20))
                    .foregroundStyle(Theme.textSecondary)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.4), value: caption(progress))

                ZStack(alignment: .bottomTrailing) {
                    Canvas { ctx, sz in drawDots(ctx, sz, t) }
                    Text("\(Int(progress * 100))%")
                        .font(.system(size: 17, weight: .medium).monospacedDigit())
                        .foregroundStyle(Theme.textPrimary.opacity(0.85))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(Color(white: 0.16)))
                        .overlay(Capsule().stroke(Color.white.opacity(0.1), lineWidth: 0.6))
                        .padding(18)
                }
                .aspectRatio(CGFloat(size.width) / CGFloat(size.height), contentMode: .fit)
                .frame(maxWidth: size.width > size.height ? .infinity : 320)
            }
        }
        .padding(.vertical, 4)
        .onAppear {
            if let s = Self.starts[key] { start = s } else { Self.starts[key] = start }
        }
    }

    private func caption(_ p: Double) -> String {
        if editing { return p < 0.5 ? tr("กำลังแก้รูป") : tr("กำลังเก็บรายละเอียด") }
        switch p {
        case ..<0.3: return tr("กำลังร่างภาพ")
        case ..<0.6: return tr("กำลังเติมรายละเอียด")
        case ..<0.85: return tr("กำลังลงสี")
        default: return tr("ใกล้เสร็จแล้ว")
        }
    }

    /// Faint dot grid with two soft glows drifting across it.
    private func drawDots(_ ctx: GraphicsContext, _ sz: CGSize, _ t: Double) {
        let gap: CGFloat = 20
        let cols = Int(sz.width / gap), rows = Int(sz.height / gap)
        guard cols > 1, rows > 1 else { return }
        let ox = (sz.width - CGFloat(cols - 1) * gap) / 2
        let oy = (sz.height - CGFloat(rows - 1) * gap) / 2
        let blobs: [CGPoint] = [
            CGPoint(x: 0.5 + 0.32 * sin(t * 0.55), y: 0.5 + 0.34 * cos(t * 0.43)),
            CGPoint(x: 0.5 + 0.30 * cos(t * 0.37 + 2.0), y: 0.5 + 0.36 * sin(t * 0.61 + 1.0))
        ]
        let radius = Double(min(sz.width, sz.height)) * 0.2
        for r in 0..<rows {
            for c in 0..<cols {
                // Rounded corners: skip the corner dots like the reference.
                if (r == 0 || r == rows - 1) && (c == 0 || c == cols - 1) { continue }
                let x = ox + CGFloat(c) * gap, y = oy + CGFloat(r) * gap
                var glow = 0.0
                for b in blobs {
                    let dx = Double(x) - Double(b.x * sz.width), dy = Double(y) - Double(b.y * sz.height)
                    glow += exp(-(dx * dx + dy * dy) / (2 * radius * radius))
                }
                glow = min(glow, 1)
                // Small shimmer so the grid feels alive.
                let shimmer = 0.5 + 0.5 * sin(t * 2.2 + Double(r * 7 + c * 13))
                let alpha = 0.16 + glow * (0.55 + 0.25 * shimmer)
                let d: CGFloat = 2.0 + CGFloat(glow) * 1.2
                ctx.fill(Path(ellipseIn: CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d)),
                         with: .color(dotBlue.opacity(alpha)))
            }
        }
    }
}

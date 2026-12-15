import Foundation
import Security
import SwiftUI

enum Keychain {
    private static let service = "app.mali.chat"

    static func get(_ key: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func set(_ value: String, for key: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: return tr("ตามระบบ")
        case .light: return tr("สว่าง")
        case .dark: return tr("มืด")
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

final class AppSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var anthropicKey: String { didSet { Keychain.set(anthropicKey, for: "anthropicKey") } }
    @Published var geminiKey: String { didSet { Keychain.set(geminiKey, for: "geminiKey") } }
    @Published var groqKey: String { didSet { Keychain.set(groqKey, for: "groqKey") } }

    @Published var modelID: String { didSet { defaults.set(modelID, forKey: "modelID") } }
    @Published var customModelID: String { didSet { defaults.set(customModelID, forKey: "customModelID") } }
    @Published var customProvider: Provider { didSet { defaults.set(customProvider.rawValue, forKey: "customProvider") } }

    @Published var systemPrompt: String { didSet { defaults.set(systemPrompt, forKey: "systemPrompt") } }
    @Published var showThinking: Bool { didSet { defaults.set(showThinking, forKey: "showThinking") } }
    @Published var maxTokens: Int { didSet { defaults.set(maxTokens, forKey: "maxTokens") } }
    @Published var userName: String { didSet { defaults.set(userName, forKey: "userName") } }
    @Published var appearance: AppearanceMode { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }
    @Published var haptics: Bool { didSet { defaults.set(haptics, forKey: "haptics") } }
    @Published var webSearch: Bool { didSet { defaults.set(webSearch, forKey: "webSearch") } }
    /// Deep Research mode: many web searches, then a long report with sources. Not saved between launches.
    @Published var deepResearch = false
    @Published var style: ResponseStyle { didSet { defaults.set(style.rawValue, forKey: "style") } }
    @Published var aboutUser: String { didSet { defaults.set(aboutUser, forKey: "aboutUser") } }
    @Published var memoryEnabled: Bool { didSet { defaults.set(memoryEnabled, forKey: "memoryEnabled") } }
    @Published var hasOnboarded: Bool { didSet { defaults.set(hasOnboarded, forKey: "hasOnboarded") } }
    @Published var appLockEnabled: Bool { didSet { defaults.set(appLockEnabled, forKey: "appLockEnabled") } }
    @Published var language: AppLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: "appLanguage")
            L10n.language = language
        }
    }
    @Published var skillsAuto: Bool { didSet { defaults.set(skillsAuto, forKey: "skillsAuto") } }
    @Published var inlineVisualsEnabled: Bool { didSet { defaults.set(inlineVisualsEnabled, forKey: "inlineVisualsEnabled") } }
    @Published var fileCreationEnabled: Bool { didSet { defaults.set(fileCreationEnabled, forKey: "fileCreationEnabled") } }
    @Published var artifactsEnabled: Bool { didSet { defaults.set(artifactsEnabled, forKey: "artifactsEnabled") } }
    /// Voice mode uses Gemini Live (natural voice, interruptible) when a Gemini key is set.
    @Published var liveVoice: Bool { didSet { defaults.set(liveVoice, forKey: "liveVoice") } }
    @Published var liveVoiceName: String { didSet { defaults.set(liveVoiceName, forKey: "liveVoiceName") } }
    /// Agent: lets the AI add events, open apps, navigate, call, message and run Shortcuts.
    @Published var agentEnabled: Bool { didSet { defaults.set(agentEnabled, forKey: "agentEnabled") } }
    @Published var agentAutoOpen: Bool { didSet { defaults.set(agentAutoOpen, forKey: "agentAutoOpen") } }
    @Published var mapsApp: String { didSet { defaults.set(mapsApp, forKey: "mapsApp") } }
    @Published var agentShortcuts: [String] { didSet { defaults.set(agentShortcuts, forKey: "agentShortcuts") } }
    @Published var browserEnabled: Bool { didSet { defaults.set(browserEnabled, forKey: "browserEnabled") } }
    @Published var locationEnabled: Bool { didSet { defaults.set(locationEnabled, forKey: "locationEnabled") } }

    init() {
        anthropicKey = Keychain.get("anthropicKey")
        geminiKey = Keychain.get("geminiKey")
        groqKey = Keychain.get("groqKey")
        // Fall back to the default model if the saved one was removed or is locked.
        // v5.2: Auto becomes the default model once for everyone.
        if !defaults.bool(forKey: "didMigrateAuto") {
            defaults.set(true, forKey: "didMigrateAuto")
            defaults.set(ModelOption.autoID, forKey: "modelID")
        }
        let savedModel = defaults.string(forKey: "modelID") ?? ModelOption.defaultID
        if savedModel == "custom" {
            modelID = savedModel
        } else if let preset = ModelOption.presets.first(where: { $0.id == savedModel }), !preset.isLocked {
            modelID = savedModel
        } else {
            modelID = ModelOption.defaultID
        }
        customModelID = defaults.string(forKey: "customModelID") ?? ""
        customProvider = Provider(rawValue: defaults.string(forKey: "customProvider") ?? "") ?? .gemini
        systemPrompt = defaults.string(forKey: "systemPrompt") ?? "You are a helpful, friendly assistant. Reply in the same language the user writes in. Use Markdown when it helps readability."
        showThinking = defaults.object(forKey: "showThinking") as? Bool ?? true
        let storedMax = defaults.integer(forKey: "maxTokens")
        maxTokens = storedMax > 0 ? storedMax : 16000
        userName = defaults.string(forKey: "userName") ?? ""
        appearance = AppearanceMode(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        haptics = defaults.object(forKey: "haptics") as? Bool ?? true
        webSearch = defaults.object(forKey: "webSearch") as? Bool ?? false
        style = ResponseStyle(rawValue: defaults.string(forKey: "style") ?? "") ?? .normal
        aboutUser = defaults.string(forKey: "aboutUser") ?? ""
        artifactsEnabled = defaults.object(forKey: "artifactsEnabled") as? Bool ?? true
        liveVoice = defaults.object(forKey: "liveVoice") as? Bool ?? true
        liveVoiceName = defaults.string(forKey: "liveVoiceName") ?? "Kore"
        agentEnabled = defaults.object(forKey: "agentEnabled") as? Bool ?? true
        agentAutoOpen = defaults.object(forKey: "agentAutoOpen") as? Bool ?? true
        mapsApp = defaults.string(forKey: "mapsApp") ?? "google"
        agentShortcuts = defaults.stringArray(forKey: "agentShortcuts") ?? []
        browserEnabled = defaults.object(forKey: "browserEnabled") as? Bool ?? true
        locationEnabled = defaults.object(forKey: "locationEnabled") as? Bool ?? true
        inlineVisualsEnabled = defaults.object(forKey: "inlineVisualsEnabled") as? Bool ?? true
        skillsAuto = defaults.object(forKey: "skillsAuto") as? Bool ?? true
        language = L10n.language
        fileCreationEnabled = defaults.object(forKey: "fileCreationEnabled") as? Bool ?? true
        appLockEnabled = defaults.object(forKey: "appLockEnabled") as? Bool ?? false
        memoryEnabled = defaults.object(forKey: "memoryEnabled") as? Bool ?? true
        // People updating from an older version already have a key: skip the welcome screens.
        let hadKey = !Keychain.get("anthropicKey").isEmpty || !Keychain.get("geminiKey").isEmpty || !Keychain.get("groqKey").isEmpty
        hasOnboarded = defaults.object(forKey: "hasOnboarded") as? Bool ?? hadKey
    }

    /// System prompt + personal info + style + today's date, for the model that will answer.
    func composedSystemPrompt(for model: ModelOption, needs: PromptNeeds = .all) -> String {
        var parts: [String] = []
        parts.append("""
        You are Clay, the AI assistant inside the Clay app. Clay was created by Claycover'Teams.
        If someone asks who you are, what your name is, or who made you, say you are Clay, made by Claycover'Teams.
        Clay is powered by the \(model.name) model (\(model.provider.company)); if the user asks specifically which underlying model or company's technology you run on, answer honestly.
        """)
        if !model.provider.supportsAttachments {
            parts.append("You cannot see images or PDF files in this conversation. If the user refers to an attachment you can't see, say so briefly and ask them to describe it or paste the text.")
        }
        let base = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !base.isEmpty { parts.append(base) }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEEE, d MMMM yyyy, HH:mm"
        parts.append("Current date and time (user's local time): \(formatter.string(from: Date())).")

        let name = userName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { parts.append("The user's name is \(name).") }

        let about = aboutUser.trimmingCharacters(in: .whitespacesAndNewlines)
        if !about.isEmpty { parts.append("What the user wants you to know about them and how to respond:\n\(about)") }

        if !style.instruction.isEmpty { parts.append("Response style: \(style.instruction)") }
        // Only the instructions this message is likely to need: a shorter prompt answers faster and uses less quota.
        if artifactsEnabled && needs.artifacts { parts.append(ArtifactParser.systemInstructions) }
        if inlineVisualsEnabled && needs.visuals { parts.append(ArtifactParser.visualInstructions) }
        if fileCreationEnabled && needs.files { parts.append(ArtifactParser.fileInstructions) }
        if ImageGenerator.isEnabled && needs.images { parts.append(ImagePrompt.instructions) }
        if agentEnabled && needs.agent {
            parts.append(AgentPrompt.instructions(shortcuts: agentShortcuts, mapsApp: mapsApp, browser: browserEnabled))
            if let connectors = ConnectorPrompt.instructions() { parts.append(connectors) }
            if let google = GooglePrompt.instructions() { parts.append(google) }
        }
        let skipped = [
            artifactsEnabled && !needs.artifacts ? "build apps, web pages, documents and code as artifacts" : nil,
            inlineVisualsEnabled && !needs.visuals ? "draw charts and diagrams" : nil,
            fileCreationEnabled && !needs.files ? "create downloadable files" : nil,
            ImageGenerator.isEnabled && !needs.images ? "generate pictures (drawings, photos, logos)" : nil,
            agentEnabled && !needs.agent ? "act on the iPhone (calendar, reminders, alarms, maps, opening apps, calls, messages, Shortcuts, a web browser, searching past chats)" : nil,
        ].compactMap { $0 }
        if !skipped.isEmpty {
            parts.append("Clay can also " + skipped.joined(separator: ", ") + ". If the user asks for one of these, tell them briefly you can do it and ask them to confirm in one short line (e.g. \"Want me to do that?\"); the detailed instructions arrive with their next message.")
        }
        return parts.joined(separator: "\n\n")
    }

    /// Instructions for a Gemini Live voice call: who Clay is, who the user is, and how to talk.
    func liveSystemPrompt(extras: String) -> String {
        var parts: [String] = []
        parts.append("""
        You are Clay, the AI assistant inside the Clay app. Clay was created by Claycover'Teams.
        If someone asks who you are, what your name is, or who made you, say you are Clay, made by Claycover'Teams.
        Right now you are in a live voice call with the user, powered by Google's Gemini Live; if asked specifically which underlying model you run on, answer honestly.
        Talk like a warm, natural person on a phone call: short, conversational sentences, no Markdown, no lists, no code blocks, no tags or emoji.
        Keep most replies to a few sentences unless the user asks for more detail. It's fine to ask a short follow-up question.
        Always reply in the language the user is speaking. The user's preferred spoken language is \(SpeechLanguage.current == .th ? "Thai" : "English").
        If the user turns on their camera you will receive frames from it; use what you see when it's relevant, and say so if the image is unclear.
        """)
        let base = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !base.isEmpty { parts.append(base) }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEEE, d MMMM yyyy, HH:mm"
        parts.append("Current date and time (user's local time): \(formatter.string(from: Date())).")

        let name = userName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { parts.append("The user's name is \(name).") }
        let about = aboutUser.trimmingCharacters(in: .whitespacesAndNewlines)
        if !about.isEmpty { parts.append("What the user wants you to know about them and how to respond:\n\(about)") }
        return parts.joined(separator: "\n\n") + extras
    }

    /// Model that will be used for the next request.
    var currentModel: ModelOption {
        if let preset = ModelOption.presets.first(where: { $0.id == modelID }) {
            return preset.isLocked ? ModelOption.defaultModel : preset
        }
        let id = customModelID.trimmingCharacters(in: .whitespaces)
        if id.isEmpty || ModelOption.isProviderLocked(customProvider) {
            return ModelOption.defaultModel
        }
        return ModelOption(id: id, name: id, subtitle: tr("กำหนดเอง"), provider: customProvider)
    }

    func apiKey(for provider: Provider) -> String {
        switch provider {
        case .anthropic: return anthropicKey.trimmingCharacters(in: .whitespacesAndNewlines)
        case .gemini: return geminiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        case .groq: return groqKey.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    // MARK: - Auto model

    /// What kind of message this is, for Auto mode.
    enum RouteKind {
        case quick, general, writing, reasoning, vision, web

        var label: String {
            switch self {
            case .quick: return tr("ถามสั้น")
            case .general: return tr("ทั่วไป")
            case .writing: return tr("งานเขียน")
            case .reasoning: return tr("คิดลึก")
            case .vision: return tr("ดูรูป/ไฟล์")
            case .web: return tr("ค้นเว็บ")
            }
        }
    }

    struct ModelRoute {
        let primary: ModelOption
        /// Tried in order if the one before fails without writing anything.
        var fallbacks: [ModelOption] = []
        var kind: RouteKind = .general
        /// Groq gpt-oss reasoning effort / Gemini thinking budget hint: "low" answers fastest.
        var effort: String? = nil
        var fallback: ModelOption? { fallbacks.first }
    }

    static func classify(_ messages: [ChatMessage], webSearch: Bool) -> RouteKind {
        let recent = messages.suffix(8)
        if recent.contains(where: { !$0.images.isEmpty || $0.files.contains { $0.isPDF } }) { return .vision }
        let text = messages.last(where: { $0.role == .user })?.text ?? ""
        if webSearch { return .web }
        if looksComplex(text) { return .reasoning }
        if looksLikeWriting(text) { return .writing }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= 60 && !trimmed.contains("\n") { return .quick }
        return .general
    }

    static func looksLikeWriting(_ text: String) -> Bool {
        let t = text.lowercased()
        if t.count > 400 { return true }
        let words = [
            "เขียน", "แต่ง", "บทความ", "เรียงความ", "เรื่องสั้น", "นิยาย", "กลอน", "สุนทรพจน์", "แคปชั่น", "โพสต์", "สรุป", "แปล", "เรียบเรียง",
            "รายงาน", "จดหมาย", "อีเมล", "proposal", "essay", "story", "poem", "write", "rewrite", "summar", "translate", "caption",
            "blog", "article", "email", "letter", "script for", "speech"
        ]
        return words.contains { t.contains($0) }
    }

    /// Picks the model for the next reply. Only does anything special in Auto mode.
    func route(for messages: [ChatMessage]) -> ModelRoute {
        let chosen = currentModel
        guard chosen.isAuto else { return ModelRoute(primary: chosen) }

        let hasGemini = !apiKey(for: .gemini).isEmpty
        let hasGroq = !apiKey(for: .groq).isEmpty
        let kind = Self.classify(messages, webSearch: webSearch)

        var order: [ModelOption]
        var effort: String?
        switch kind {
        case .vision:
            order = [.flashLite, .hydrogen, .gptOss120]
            if let text = messages.last(where: { $0.role == .user })?.text, Self.looksComplex(text) { order = [.hydrogen, .flashLite, .gptOss120] }
        case .web:
            order = [.flashLite, .hydrogen, .gptOss120]
        case .reasoning:
            order = hasGroq ? [.gptOss120, .hydrogen, .flashLite] : [.hydrogen, .flashLite]
        case .writing:
            order = hasGemini ? [.hydrogen, .gptOss120, .flashLite] : [.gptOss120, .gptOss20]
        case .quick:
            order = hasGroq ? [.gptOss20, .flashLite, .gptOss120] : [.flashLite, .hydrogen]
            effort = "low"
        case .general:
            order = hasGemini ? [.flashLite, .gptOss120, .hydrogen] : [.gptOss120, .gptOss20]
        }
        // Only models we have a key for; keep at least one so the user gets a clear "add a key" error.
        var usable = order.filter { !apiKey(for: $0.provider).isEmpty }
        if usable.isEmpty { usable = [order[0]] }
        var seen = Set<String>()
        usable = usable.filter { seen.insert($0.id).inserted }
        return ModelRoute(primary: usable[0], fallbacks: Array(usable.dropFirst().prefix(2)), kind: kind, effort: effort)
    }

    /// Code, maths or long multi-part questions go to the stronger reasoning model.
    static func looksComplex(_ text: String) -> Bool {
        let t = text.lowercased()
        if t.count > 700 || t.contains("```") { return true }
        let keywords = [
            "code", "โค้ด", "โค๊ด", "script", "สคริปต์", "สคริป", "function", "ฟังก์ชัน", "bug", "บั๊ก", "error", "debug",
            "lua", "roblox", "python", "javascript", "typescript", "swift", "java", "c++", "html", "css", "sql", "api",
            "algorithm", "อัลกอริทึม", "คำนวณ", "สมการ", "คณิต", "math", "พิสูจน์", "โจทย์", "ฟิสิกส์", "สถิติ",
            "วิเคราะห์", "เปรียบเทียบ", "step by step", "ทีละขั้น", "อธิบายละเอียด"
        ]
        return keywords.contains { t.contains($0) }
    }
}

// MARK: - Which instructions a message needs

/// Decides which long instruction blocks go into the system prompt for this turn.
struct PromptNeeds {
    var artifacts = true
    var visuals = true
    var files = true
    var agent = true
    var images = true

    static let all = PromptNeeds()

    private static let artifactWords = [
        "artifact", "app", "แอป", "เว็บไซต์", "website", "web page", "หน้าเว็บ", "landing", "html", "react", "css", "javascript",
        "เกม", "game", "โค้ด", "code", "โปรแกรม", "program", "script", "สคริปต์", "เขียนให้", "สร้าง", "build", "create", "make",
        "ออกแบบ", "design", "ui", "เอกสาร", "document", "รายงาน", "report", "บทความ", "article", "จดหมาย", "letter", "แก้", "edit", "update",
        "เครื่องคิดเลข", "calculator", "todo", "dashboard", "แดชบอร์ด", "svg", "mermaid", "lua", "python",
    ]
    private static let visualWords = [
        "กราฟ", "graph", "chart", "แผนภูมิ", "แผนภาพ", "diagram", "flowchart", "ผังงาน", "mind map", "มายด์แมพ", "ไทม์ไลน์", "timeline",
        "เปรียบเทียบ", "compare", "สถิติ", "statistic", "แนวโน้ม", "trend", "สัดส่วน", "เปอร์เซ็นต์", "percent", "%", "visual", "ภาพประกอบ",
        "วาด", "draw", "อธิบาย", "explain", "how does", "ทำงานยังไง", "โครงสร้าง", "structure", "ข้อมูล", "data",
    ]
    private static let fileWords = [
        "ไฟล์", "file", "csv", "excel", "xlsx", "pdf", "json", "markdown", ".md", "txt", "docx", "word", "ดาวน์โหลด", "download",
        "export", "ส่งออก", "บันทึกเป็น", "save as", "ตาราง", "table", "spreadsheet",
        "เอ็กเซล", "เอกเซล", "เวิร์ด", "พาวเวอร์พอยต์", "พาวเวอร์พอย", "powerpoint", "pptx", "สไลด์", "slide", "พรีเซนต์", "presentation",
        "นำเสนอ", "deck", "งบประมาณ", "budget", "สูตร", "formula",
    ]
    private static let agentWords = [
        // calendar, reminders, alarms
        "นัด", "ปฏิทิน", "ตารางงาน", "ประชุม", "เตือน", "ปลุก", "ตั้งเวลา", "จับเวลา", "นาฬิกา", "พรุ่งนี้", "มะรืน", "วันนี้มีอะไร", "ว่างไหม", "ว่างมั้ย",
        "calendar", "event", "meeting", "schedule", "remind", "reminder", "alarm", "timer", "wake me", "tomorrow", "am i free",
        // maps, apps, calls, messages
        "นำทาง", "ทางไป", "ไปยัง", "เส้นทาง", "แผนที่", "แถวนี้", "ใกล้", "ที่นี่", "ตอนนี้อยู่", "อากาศ", "ฝน",
        "navigate", "directions", "route", "map", "near me", "nearby", "around here", "weather",
        "เปิด", "open", "launch", "youtube", "spotify", "เพลง", "music", "play",
        "โทร", "call", "ส่ง", "send", "ไลน์", "line", "sms", "ข้อความหา", "message", "text ", "อีเมล", "email", "mail", "whatsapp",
        "คำสั่งลัด", "shortcut", "ปิดเครื่อง", "wifi", "wi-fi", "บลูทูธ", "bluetooth", "ความสว่าง", "brightness",
        // web & past chats
        "เว็บ", "เบราว์เซอร์", "browser", "web", "site", "http", ".com", ".co.th", "ราคา", "price", "รอบหนัง", "showtime", "shopee", "lazada",
        "แชทเก่า", "แชตเก่า", "เคยคุย", "เคยถาม", "เคยบอก", "ครั้งก่อน", "past chat", "we talked", "last time", "earlier chat",
        "เบอร์", "รายชื่อ", "contact", "phone",
        // Google
        "gmail", "inbox", "จดหมาย", "เมล", "drive", "ไดรฟ์", "google doc", "กูเกิลด็อก", "ชีต", "sheet", "เอกสารใน",
        // running code
        "คำนวณ", "calculate", "รันโค้ด", "run code", "run this", "รันให้", "วิเคราะห์ข้อมูล", "analyze", "จำลอง", "simulate",
        "python", "javascript", "สุ่ม", "random", "ความน่าจะเป็น", "probability",
    ]

    private static let locationWords = [
        "แถวนี้", "ใกล้", "ที่นี่", "ตรงนี้", "อยู่ที่ไหน", "ตอนนี้อยู่", "อากาศ", "ฝน", "ร้อนไหม", "หนาวไหม", "นำทาง", "ทางไป", "ไปยัง",
        "ร้าน", "ปั๊ม", "โรงพยาบาล", "ไกลไหม", "กี่กิโล",
        "near", "nearby", "around here", "close to me", "where am i", "weather", "rain", "directions", "how far", "local",
    ]

    /// True when the reply would be better with the user's location.
    static func wantsLocation(_ messages: [ChatMessage]) -> Bool {
        guard let last = messages.last(where: { $0.role == .user && !$0.isHidden }) else { return false }
        let text = last.text.lowercased()
        return locationWords.contains { text.contains($0) }
    }

    /// Looks at the latest user message (and, for short follow-ups like "ok, do it", what came before).
    static func detect(_ messages: [ChatMessage]) -> PromptNeeds {
        guard let lastUser = messages.last(where: { $0.role == .user }) else { return .all }
        // A follow-up carrying lookup results: the agent is mid-task.
        if lastUser.isHidden {
            var n = PromptNeeds(artifacts: false, visuals: false, files: false, agent: true, images: false)
            n.inherit(from: messages)
            return n
        }
        let text = lastUser.text.lowercased()
        func has(_ words: [String]) -> Bool { words.contains { text.contains($0) } }

        var n = PromptNeeds(artifacts: has(artifactWords), visuals: has(visualWords), files: has(fileWords),
                            agent: has(agentWords) || ConnectorPrompt.mentioned(in: text), images: has(ImagePrompt.words))
        if !lastUser.images.isEmpty { n.images = true }
        if !lastUser.files.isEmpty { n.files = n.files || has(["แก้", "edit", "สรุป", "summar", "แปลง", "convert"]) ; n.visuals = true }
        n.inherit(from: messages)
        // Short replies ("ok", "ทำเลย", "yes"): keep everything that was in play.
        if text.count < 25 {
            n.inherit(from: messages, deep: true)
        }
        return n
    }

    /// Keep instructions the conversation has been using, so edits and follow-ups still work.
    private mutating func inherit(from messages: [ChatMessage], deep: Bool = false) {
        let recent = messages.filter { $0.role == .assistant }.suffix(deep ? 4 : 2)
        for m in recent {
            let t = m.text
            if t.contains("<artifact") { artifacts = true }
            if t.contains("<visual") { visuals = true }
            if t.contains("<file") { files = true }
            if t.contains("<action") { agent = true }
            if t.contains("type=\"image") { images = true }
        }
        if deep, let last = recent.last, last.text.count < 600, last.text.contains("?") {
            // The previous answer asked the user something short (e.g. "Want me to do that?"): give the next turn everything.
            artifacts = true; visuals = true; files = true; agent = true; images = true
        }
    }
}

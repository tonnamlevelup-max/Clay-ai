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
    func composedSystemPrompt(for model: ModelOption) -> String {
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
        if artifactsEnabled { parts.append(ArtifactParser.systemInstructions) }
        if inlineVisualsEnabled { parts.append(ArtifactParser.visualInstructions) }
        if fileCreationEnabled { parts.append(ArtifactParser.fileInstructions) }
        if agentEnabled { parts.append(AgentPrompt.instructions(shortcuts: agentShortcuts, mapsApp: mapsApp, browser: browserEnabled)) }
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

    struct ModelRoute {
        let primary: ModelOption
        let fallback: ModelOption?
    }

    /// Picks the model for the next reply. Only does anything special in Auto mode.
    func route(for messages: [ChatMessage]) -> ModelRoute {
        let chosen = currentModel
        guard chosen.isAuto else { return ModelRoute(primary: chosen, fallback: nil) }

        let hasGemini = !apiKey(for: .gemini).isEmpty
        let hasGroq = !apiKey(for: .groq).isEmpty
        let lastText = messages.last(where: { $0.role == .user })?.text ?? ""
        let needsGemini = webSearch || messages.contains { !$0.images.isEmpty || $0.files.contains { $0.isPDF } }

        let primary: ModelOption
        if needsGemini {
            primary = hasGemini ? .flashLite : .gptOss120
        } else if Self.looksComplex(lastText) {
            primary = hasGroq ? .gptOss120 : .hydrogen
        } else {
            primary = hasGemini ? .flashLite : (hasGroq ? .gptOss20 : .flashLite)
        }

        var fallback: ModelOption?
        switch primary.provider {
        case .gemini:
            if hasGroq { fallback = .gptOss120 } else if primary.id != ModelOption.flashLite.id { fallback = .flashLite }
        case .groq:
            if hasGemini { fallback = .flashLite }
        case .anthropic:
            fallback = nil
        }
        return ModelRoute(primary: primary, fallback: fallback)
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

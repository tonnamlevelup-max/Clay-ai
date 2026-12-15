import Foundation

enum Role: String, Codable {
    case user
    case assistant
}

struct ImageAttachment: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var fileName: String
    var mediaType: String = "image/jpeg"
}

/// A PDF or plain-text file attached to a message.
struct FileAttachment: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var storedName: String
    var displayName: String
    var mediaType: String
    var isText: Bool
    var size: Int

    var isPDF: Bool { mediaType == "application/pdf" }
}

struct SourceLink: Identifiable, Codable, Hashable {
    var title: String
    var url: String
    var id: String { url }

    var host: String {
        URL(string: url)?.host?.replacingOccurrences(of: "www.", with: "") ?? url
    }
}

struct ChatMessage: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var role: Role
    var text: String
    var thinking: String = ""
    var images: [ImageAttachment] = []
    var files: [FileAttachment] = []
    var sources: [SourceLink] = []
    var searchQueries: [String] = []
    var isError: Bool = false
    var modelName: String = ""
    var createdAt: Date = Date()
    var reaction: String? = nil
    var skillID: UUID? = nil
    /// Earlier and current versions of an AI reply (after "retry"); `text` is the one shown.
    var variants: [String] = []
    var variantIndex: Int = 0
    /// Agent: results of the actions in this reply, keyed by the action's position ("0", "1", …).
    var actionResults: [String: AgentResult] = [:]
    /// Agent: lookup results sent back to the AI; kept in the history but not shown.
    var isHidden: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, role, text, thinking, images, files, sources, searchQueries, isError, modelName, createdAt, reaction, skillID, variants, variantIndex, actionResults, isHidden
    }
}

extension ChatMessage {
    /// Tolerant decoding so chats saved by older versions still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(role: try c.decode(Role.self, forKey: .role),
                  text: try c.decodeIfPresent(String.self, forKey: .text) ?? "")
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        thinking = try c.decodeIfPresent(String.self, forKey: .thinking) ?? ""
        images = try c.decodeIfPresent([ImageAttachment].self, forKey: .images) ?? []
        files = try c.decodeIfPresent([FileAttachment].self, forKey: .files) ?? []
        sources = try c.decodeIfPresent([SourceLink].self, forKey: .sources) ?? []
        searchQueries = try c.decodeIfPresent([String].self, forKey: .searchQueries) ?? []
        isError = try c.decodeIfPresent(Bool.self, forKey: .isError) ?? false
        modelName = try c.decodeIfPresent(String.self, forKey: .modelName) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        reaction = try c.decodeIfPresent(String.self, forKey: .reaction)
        skillID = try c.decodeIfPresent(UUID.self, forKey: .skillID)
        variants = try c.decodeIfPresent([String].self, forKey: .variants) ?? []
        variantIndex = try c.decodeIfPresent(Int.self, forKey: .variantIndex) ?? 0
        actionResults = (try? c.decodeIfPresent([String: AgentResult].self, forKey: .actionResults)) ?? [:]
        isHidden = try c.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false
    }
}

struct Conversation: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String = tr("แชตใหม่")
    var messages: [ChatMessage] = []
    var updatedAt: Date = Date()
    var isStarred: Bool = false
    var projectID: UUID? = nil
    var theme: String? = nil
    /// Incognito chats are never saved and don't use memory.
    var isIncognito: Bool = false
    /// Long chats: older messages condensed into this summary so the model keeps the context.
    var contextSummary: String = ""
    /// Last message covered by `contextSummary`.
    var summaryThroughID: UUID? = nil
    /// Short description of the chat, shared with other chats in the same project.
    var brief: String = ""

    var chatTheme: ChatTheme { ChatTheme(rawValue: theme ?? "") ?? .clay }

    enum CodingKeys: String, CodingKey {
        case id, title, messages, updatedAt, isStarred, projectID, theme, contextSummary, summaryThroughID, brief
    }

    /// The whole chat as Markdown, for sharing / exporting.
    var markdown: String {
        var out = "# \(title)\n\n"
        for m in messages where !m.isError && !m.isHidden {
            out += m.role == .user ? tr("**คุณ:**\n\n") : "**AI\(m.modelName.isEmpty ? "" : " (\(m.modelName))"):**\n\n"
            for f in m.files { out += "📎 \(f.displayName)\n\n" }
            if !m.images.isEmpty { out += trf("🖼️ รูปภาพ %@ รูป\n\n", m.images.count) }
            out += m.text + "\n\n"
            if !m.sources.isEmpty {
                out += tr("แหล่งข้อมูล:\n")
                for s in m.sources { out += "- [\(s.title)](\(s.url))\n" }
                out += "\n"
            }
            out += "---\n\n"
        }
        return out
    }
}

extension Conversation {
    /// Tolerant decoding so chats saved by older versions still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? tr("แชตใหม่")
        messages = try c.decodeIfPresent([ChatMessage].self, forKey: .messages) ?? []
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        isStarred = try c.decodeIfPresent(Bool.self, forKey: .isStarred) ?? false
        projectID = try c.decodeIfPresent(UUID.self, forKey: .projectID)
        theme = try c.decodeIfPresent(String.self, forKey: .theme)
        contextSummary = try c.decodeIfPresent(String.self, forKey: .contextSummary) ?? ""
        summaryThroughID = try c.decodeIfPresent(UUID.self, forKey: .summaryThroughID)
        brief = try c.decodeIfPresent(String.self, forKey: .brief) ?? ""
    }
}

/// A group of chats that share instructions and reference files.
struct Project: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var emoji: String = "📁"
    var instructions: String = ""
    var files: [FileAttachment] = []
    var createdAt: Date = Date()
}

/// One thing the AI remembers about the user across chats.
struct MemoryItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var text: String
    var createdAt: Date = Date()
    /// Set when the fact only matters inside one project.
    var projectID: UUID? = nil
    var updatedAt: Date? = nil

    init(text: String, projectID: UUID? = nil) {
        self.text = text
        self.projectID = projectID
    }

    enum CodingKeys: String, CodingKey { case id, text, createdAt, projectID, updatedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        projectID = try c.decodeIfPresent(UUID.self, forKey: .projectID)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
    }
}

enum Provider: String, Codable, CaseIterable, Identifiable {
    case anthropic
    case gemini
    case groq

    var id: String { rawValue }

    var company: String {
        switch self {
        case .anthropic: return "Anthropic"
        case .gemini: return "Google"
        case .groq: return "Groq (open-source model)"
        }
    }

    /// Can read images / PDFs and search the web through our integration.
    var supportsAttachments: Bool { self != .groq }
    var supportsWebSearch: Bool { self != .groq }

    var displayName: String {
        switch self {
        case .anthropic: return "Claude (Anthropic)"
        case .gemini: return "Gemini (Google)"
        case .groq: return "Groq"
        }
    }
}

enum ResponseStyle: String, CaseIterable, Identifiable {
    case normal, concise, detailed, formal, casual

    var id: String { rawValue }

    var label: String {
        switch self {
        case .normal: return tr("ปกติ")
        case .concise: return tr("กระชับ")
        case .detailed: return tr("อธิบายละเอียด")
        case .formal: return tr("ทางการ")
        case .casual: return tr("เป็นกันเอง")
        }
    }

    var icon: String {
        switch self {
        case .normal: return "text.alignleft"
        case .concise: return "text.badge.minus"
        case .detailed: return "text.badge.plus"
        case .formal: return "briefcase"
        case .casual: return "face.smiling"
        }
    }

    var instruction: String {
        switch self {
        case .normal: return ""
        case .concise: return "Keep replies short and direct. Skip preamble and unnecessary detail."
        case .detailed: return "Give thorough, well-structured explanations with examples and step-by-step reasoning where useful."
        case .formal: return "Use a formal, professional tone."
        case .casual: return "Use a warm, casual, friendly tone, like chatting with a friend."
        }
    }
}

struct ModelOption: Identifiable, Hashable {
    let id: String
    let name: String
    let subtitle: String
    let provider: Provider

    /// Set to false to unlock the Claude models.
    static let claudeLocked = true

    static let defaultID = "auto"
    static let autoID = "auto"

    var isAuto: Bool { id == ModelOption.autoID }

    var isLocked: Bool { provider == .anthropic && ModelOption.claudeLocked }

    static func isProviderLocked(_ p: Provider) -> Bool { p == .anthropic && claudeLocked }

    static var auto: ModelOption { ModelOption(id: "auto", name: "Auto", subtitle: tr("เลือกโมเดลที่เหมาะกับแต่ละข้อความให้เอง"), provider: .gemini) }

    static var flashLite: ModelOption { ModelOption(id: "gemini-flash-lite-latest", name: "Gemini Flash-Lite", subtitle: tr("เร็วมาก ประหยัด อ่านรูปและ PDF ได้"), provider: .gemini) }
    static var hydrogen: ModelOption { ModelOption(id: "gemini-4-hydrogen", name: "Gemini 4 Hydrogen", subtitle: tr("รุ่นใหม่ เก่งขึ้น เหมาะกับงานทั่วไปและโค้ด"), provider: .gemini) }
    static var gptOss120: ModelOption { ModelOption(id: "openai/gpt-oss-120b", name: "GPT-OSS 120B", subtitle: tr("บน Groq · ฉลาด เก่งโค้ดและคณิต ตอบเร็วมาก"), provider: .groq) }
    static var gptOss20: ModelOption { ModelOption(id: "openai/gpt-oss-20b", name: "GPT-OSS 20B", subtitle: tr("บน Groq · เร็วที่สุด เหมาะกับคำถามสั้นๆ"), provider: .groq) }

    static var presets: [ModelOption] { [
        auto,
        ModelOption(id: "claude-opus-5-5", name: "Claude Opus 5.5", subtitle: tr("ฉลาดที่สุด เหมาะกับงานซับซ้อน"), provider: .anthropic),
        ModelOption(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5", subtitle: tr("สมดุล เร็วและเก่ง"), provider: .anthropic),
        ModelOption(id: "claude-haiku-5-5", name: "Claude Haiku 5.5", subtitle: tr("เร็วที่สุด ราคาถูก"), provider: .anthropic),
        flashLite,
        hydrogen,
        gptOss120,
        gptOss20
    ] }

    static var defaultModel: ModelOption { auto }
}

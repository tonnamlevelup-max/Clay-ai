import SwiftUI
import AppIntents

/// Actions that arrive from outside the chat screen: Siri, Shortcuts, the widget, clay:// links.
final class AppActions: ObservableObject {
    static let shared = AppActions()

    enum Action: Equatable {
        case newChat
        case voice
        case ask(String)
    }

    @Published var pending: Action?

    /// clay://new · clay://voice · clay://ask?text=...
    func handle(_ url: URL) {
        guard url.scheme?.lowercased() == "clay" else { return }
        switch (url.host ?? "").lowercased() {
        case "voice":
            pending = .voice
        case "ask":
            let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "text" })?.value ?? ""
            pending = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .newChat : .ask(text)
        default:
            pending = .newChat
        }
    }
}

// MARK: - Siri & Shortcuts

struct AskClayIntent: AppIntent {
    static var title: LocalizedStringResource = "ถาม Clay"
    static var description = IntentDescription("ส่งคำถามหรือข้อความไปให้ Clay ตอบในแชตใหม่")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "คำถาม", requestValueDialog: "อยากถามอะไร Clay?")
    var question: String

    @MainActor
    func perform() async throws -> some IntentResult {
        AppActions.shared.pending = .ask(question)
        return .result()
    }
}

struct NewChatIntent: AppIntent {
    static var title: LocalizedStringResource = "แชตใหม่กับ Clay"
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppActions.shared.pending = .newChat
        return .result()
    }
}

struct VoiceModeIntent: AppIntent {
    static var title: LocalizedStringResource = "คุยกับ Clay ด้วยเสียง"
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppActions.shared.pending = .voice
        return .result()
    }
}

struct ClayShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AskClayIntent(),
            phrases: [
                "ถาม \(.applicationName)",
                "Ask \(.applicationName)"
            ],
            shortTitle: "ถาม Clay",
            systemImageName: "bubble.left.and.text.bubble.right"
        )
        AppShortcut(
            intent: VoiceModeIntent(),
            phrases: [
                "คุยกับ \(.applicationName)",
                "Talk to \(.applicationName)"
            ],
            shortTitle: "คุยด้วยเสียง",
            systemImageName: "waveform"
        )
        AppShortcut(
            intent: NewChatIntent(),
            phrases: [
                "แชตใหม่ใน \(.applicationName)",
                "New chat in \(.applicationName)"
            ],
            shortTitle: "แชตใหม่",
            systemImageName: "square.and.pencil"
        )
    }
}

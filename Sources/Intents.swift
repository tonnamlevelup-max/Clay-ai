import SwiftUI
import AppIntents

/// Actions that arrive from outside the chat screen: Siri, Shortcuts, the widget, clay:// links.
final class AppActions: ObservableObject {
    static let shared = AppActions()

    enum Action: Equatable {
        case newChat
        case voice
        case ask(String)
        case shared
        case type
        case last
    }

    @Published var pending: Action?
    /// Bumped to put the cursor in the chat box (widget "Ask Clay…").
    @Published var focusComposer = 0

    /// clay://new · clay://voice · clay://type · clay://last · clay://ask?text=...
    func handle(_ url: URL) {
        guard url.scheme?.lowercased() == "clay" else { return }
        switch (url.host ?? "").lowercased() {
        case "back", "oauth":
            // Returning from a shortcut Clay ran: stay where we are.
            return
        case "voice":
            pending = .voice
        case "share":
            pending = .shared
        case "type":
            pending = .type
        case "last":
            pending = .last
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
    static var title: LocalizedStringResource = "Ask Clay"
    static var description = IntentDescription("Send a question or text to Clay in a new chat")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Question", requestValueDialog: "What do you want to ask Clay?")
    var question: String

    @MainActor
    func perform() async throws -> some IntentResult {
        AppActions.shared.pending = .ask(question)
        return .result()
    }
}

struct NewChatIntent: AppIntent {
    static var title: LocalizedStringResource = "New Clay chat"
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppActions.shared.pending = .newChat
        return .result()
    }
}

struct VoiceModeIntent: AppIntent {
    static var title: LocalizedStringResource = "Talk to Clay"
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
            shortTitle: "Ask Clay",
            systemImageName: "bubble.left.and.text.bubble.right"
        )
        AppShortcut(
            intent: VoiceModeIntent(),
            phrases: [
                "คุยกับ \(.applicationName)",
                "Talk to \(.applicationName)"
            ],
            shortTitle: "Voice chat",
            systemImageName: "waveform"
        )
        AppShortcut(
            intent: NewChatIntent(),
            phrases: [
                "แชตใหม่ใน \(.applicationName)",
                "New chat in \(.applicationName)"
            ],
            shortTitle: "New chat",
            systemImageName: "square.and.pencil"
        )
    }
}

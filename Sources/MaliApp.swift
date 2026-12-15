import SwiftUI
import UIKit

@main
struct MaliApp: App {
    @StateObject private var settings = AppSettings()
    @StateObject private var store = ChatStore()

    init() {
        // Show Clay's alarms and timers even while the app is open.
        AgentNotifications.shared.install()
    }

    var body: some Scene {
        WindowGroup {
            AppContainer()
                .environment(\.locale, Locale(identifier: settings.language == .th ? "th_TH" : "en_US"))
                .environmentObject(settings)
                .environmentObject(store)
                .preferredColorScheme(settings.appearance.colorScheme)
                .tint(Theme.accent)
        }
    }
}

/// Chooses between onboarding, the lock screen and the main app.
struct AppContainer: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var store: ChatStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var locked = true
    @State private var showSplash = true
    @AppStorage("whatsNewSeen") private var whatsNewSeen = ""
    @ObservedObject private var google = GoogleAccount.shared

    var body: some View {
        ZStack {
            if !settings.hasOnboarded {
                OnboardingView()
                    .transition(.opacity)
            } else if !google.hasAccount {
                // Signed out: sign in again before using Clay.
                SignInScreen { _ in }
                    .background(Theme.background.ignoresSafeArea())
                    .transition(.opacity)
            } else {
                // Rebuilt when the language changes so every label updates.
                RootView()
                    .id(settings.language)
                if settings.appLockEnabled && locked && !showSplash {
                    LockView { withAnimation(.easeOut(duration: 0.25)) { locked = false } }
                        .transition(.opacity)
                        .zIndex(10)
                }
            }

            if settings.hasOnboarded && google.hasAccount && !showSplash
                && whatsNewSeen != WhatsNewView.version && !(settings.appLockEnabled && locked) {
                WhatsNewView { withAnimation(.easeOut(duration: 0.35)) { whatsNewSeen = WhatsNewView.version } }
                    .transition(.opacity.combined(with: .scale(scale: 1.04)))
                    .zIndex(15)
            }

            if showSplash {
                SplashView { showSplash = false }
                    .zIndex(20)
            }
        }
        .onOpenURL { url in
            AppActions.shared.handle(url)
        }
        .onChange(of: scenePhase) {
            if scenePhase == .background && settings.appLockEnabled {
                locked = true
            }
            // Live Activities: keep working a little longer in the background and show progress.
            if scenePhase == .background {
                LiveActivityManager.shared.appWentToBackground(streaming: store.isStreaming,
                                                               browsing: BrowserAgent.shared.isRunning || CodeStore.shared.anyRunning)
                let chat = store
                BackgroundKeeper.shared.isWorking = {
                    chat.isStreaming || BrowserAgent.shared.isRunning || CodeStore.shared.anyRunning
                }
                BackgroundKeeper.shared.appWentToBackground()
                CodeStore.shared.saveNow()
            } else if scenePhase == .active {
                // Opened by hand after sharing (if the share sheet couldn't switch apps itself).
                if SharedInbox.hasPending && AppActions.shared.pending == nil { AppActions.shared.pending = .shared }
                LiveActivityManager.shared.appBecameActive()
                BackgroundKeeper.shared.appBecameActive()
            }
        }
        .onChange(of: settings.appLockEnabled) {
            // Turning the lock on from Settings shouldn't lock you out immediately.
            if settings.appLockEnabled { locked = false }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var store: ChatStore
    @EnvironmentObject private var settings: AppSettings
    @State private var showSidebar = false
    @State private var showSettings = false
    @State private var dragOffset: CGFloat = 0
    @State private var tab: MainTab = .chats
    @ObservedObject private var actions = AppActions.shared
    @ObservedObject private var codeStore = CodeStore.shared
    @ObservedObject private var browserAgent = BrowserAgent.shared
    @AppStorage("fxEnabled") private var fxEnabled = true
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// iPad: the chat list stays on the left; the menu button hides or shows it.
    @State private var padSidebar = true

    private var isPad: Bool { sizeClass == .regular }

    /// The tab bar hides inside a conversation, like in the Claude app.
    private var showTabBar: Bool {
        if tab == .code { return codeStore.openID == nil }
        return tab != .chats || store.current == nil || (store.current?.messages.isEmpty ?? true)
    }

    private func openCodeSession(_ id: UUID) {
        codeStore.openID = id
        withAnimation(Theme.spring) { tab = .code }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case .chats:
            ChatView(
                openSidebar: { setSidebar(true) },
                openSettings: { showSettings = true }
            )
        case .projects:
            ProjectsTabView(openSidebar: { setSidebar(true) },
                            openChats: { withAnimation(Theme.spring) { tab = .chats } })
        case .code:
            CodeTabView(openSidebar: { setSidebar(true) })
        case .artifacts:
            ArtifactsTabView(openSidebar: { setSidebar(true) })
        }
    }

    /// Clay is doing something for you (browser, Clay Code, Deep Research): glow around the screen.
    private var isWorking: Bool {
        browserAgent.isRunning || codeStore.anyRunning || (store.isStreaming && settings.deepResearch)
    }

    var body: some View {
        Group {
            if isPad { padLayout } else { phoneLayout }
        }
        .overlay { WorkingGlow(active: fxEnabled && isWorking) }
        .onChange(of: actions.pending) {
            // Siri / widget / links always land in the chat tab.
            if actions.pending != nil {
                tab = .chats
                if showSidebar { setSidebar(false) }
                showSettings = false
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(settings)
                .environmentObject(store)
                .preferredColorScheme(settings.appearance.colorScheme)
        }
    }

    /// iPad and wide windows: sidebar + content side by side, like Claude on iPad.
    private var padLayout: some View {
        HStack(spacing: 0) {
            if padSidebar {
                SidebarView(
                    close: {},
                    openSettings: { showSettings = true },
                    showChats: { tab = .chats },
                    openCodeSession: { openCodeSession($0) }
                )
                .frame(width: 320)
                .transition(.move(edge: .leading))
                Rectangle()
                    .fill(Theme.divider)
                    .frame(width: 0.5)
                    .ignoresSafeArea()
            }
            VStack(spacing: 0) {
                padContent
                    .frame(maxWidth: 820)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if showTabBar {
                    MainTabBar(selection: $tab)
                        .frame(maxWidth: 520)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .animation(Theme.spring, value: showTabBar)
        }
        .animation(Theme.spring, value: padSidebar)
    }

    @ViewBuilder
    private var padContent: some View {
        let toggle = { withAnimation(Theme.spring) { padSidebar.toggle() } }
        switch tab {
        case .chats:
            ChatView(openSidebar: toggle, openSettings: { showSettings = true })
        case .projects:
            ProjectsTabView(openSidebar: toggle,
                            openChats: { withAnimation(Theme.spring) { tab = .chats } })
        case .code:
            CodeTabView(openSidebar: toggle)
        case .artifacts:
            ArtifactsTabView(openSidebar: toggle)
        }
    }

    private var phoneLayout: some View {
        GeometryReader { geo in
            let width = min(geo.size.width * 0.88, 380)
            ZStack(alignment: .leading) {
                // The chat recedes slightly while the sidebar is open.
                let progress = showSidebar ? max(0, 1 + min(0, dragOffset) / width) : 0
                VStack(spacing: 0) {
                    tabContent
                        .frame(maxHeight: .infinity)
                    if showTabBar {
                        MainTabBar(selection: $tab)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .background(Theme.background.ignoresSafeArea())
                .animation(Theme.spring, value: showTabBar)
                .mask {
                    RoundedRectangle(cornerRadius: fxEnabled ? 44 * progress : 0, style: .continuous)
                        .ignoresSafeArea()
                }
                .shadow(color: .black.opacity(fxEnabled ? 0.18 * progress : 0), radius: 24)
                .scaleEffect(1 - (fxEnabled ? 0.09 : 0.04) * progress, anchor: .trailing)
                .offset(x: (fxEnabled ? 56 : 24) * progress)
                .allowsHitTesting(!showSidebar)

                if showSidebar {
                    Color.black.opacity(0.22 * progress)
                        .ignoresSafeArea()
                        .onTapGesture { setSidebar(false) }
                        .transition(.opacity)
                }

                if showSidebar {
                    SidebarView(
                        close: { setSidebar(false) },
                        openSettings: {
                            setSidebar(false)
                            showSettings = true
                        },
                        showChats: { tab = .chats },
                        openCodeSession: { id in openCodeSession(id); setSidebar(false) }
                    )
                    .frame(width: width)
                    .shadow(color: .black.opacity(0.08), radius: 20, x: 4)
                    .offset(x: min(0, dragOffset))
                    .gesture(
                        DragGesture()
                            .onChanged { value in dragOffset = value.translation.width }
                            .onEnded { value in
                                if value.translation.width < -80 { setSidebar(false) }
                                withAnimation(Theme.spring) { dragOffset = 0 }
                            }
                    )
                    .transition(.move(edge: .leading))
                    .zIndex(1)
                }
            }
        }
    }

    private func setSidebar(_ open: Bool) {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        if open { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
        withAnimation(Theme.spring) {
            showSidebar = open
        }
    }
}

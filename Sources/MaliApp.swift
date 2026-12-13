import SwiftUI
import UIKit

@main
struct MaliApp: App {
    @StateObject private var settings = AppSettings()
    @StateObject private var store = ChatStore()

    var body: some Scene {
        WindowGroup {
            AppContainer()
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
    @Environment(\.scenePhase) private var scenePhase
    @State private var locked = true
    @State private var showSplash = true

    var body: some View {
        ZStack {
            if !settings.hasOnboarded {
                OnboardingView()
                    .transition(.opacity)
            } else {
                RootView()
                if settings.appLockEnabled && locked && !showSplash {
                    LockView { withAnimation(.easeOut(duration: 0.25)) { locked = false } }
                        .transition(.opacity)
                        .zIndex(10)
                }
            }

            if showSplash {
                SplashView { showSplash = false }
                    .zIndex(20)
            }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .background && settings.appLockEnabled {
                locked = true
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

    var body: some View {
        GeometryReader { geo in
            let width = min(geo.size.width * 0.84, 340)
            ZStack(alignment: .leading) {
                // The chat recedes slightly while the sidebar is open.
                let progress = showSidebar ? max(0, 1 + min(0, dragOffset) / width) : 0
                ChatView(
                    openSidebar: { setSidebar(true) },
                    openSettings: { showSettings = true }
                )
                .scaleEffect(1 - 0.04 * progress, anchor: .trailing)
                .offset(x: 24 * progress)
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
                        }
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
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(settings)
                .environmentObject(store)
                .preferredColorScheme(settings.appearance.colorScheme)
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

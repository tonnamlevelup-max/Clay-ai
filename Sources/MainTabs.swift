import SwiftUI
import UIKit

enum MainTab: Int, CaseIterable, Identifiable {
    case chats, projects, code, artifacts

    var id: Int { rawValue }

    var icon: String {
        switch self {
        case .chats: return "bubble.left.and.bubble.right"
        case .projects: return "folder"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .artifacts: return "square.on.square"
        }
    }

    var selectedIcon: String {
        switch self {
        case .chats: return "bubble.left.and.bubble.right.fill"
        case .projects: return "folder.fill"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .artifacts: return "square.on.square.fill"
        }
    }

    var title: String {
        switch self {
        case .chats: return tr("แชต")
        case .projects: return tr("โปรเจกต์")
        case .code: return "Code"
        case .artifacts: return "Artifacts"
        }
    }
}

// MARK: - Bottom tab bar

struct MainTabBar: View {
    @Binding var selection: MainTab

    var body: some View {
        HStack(spacing: 0) {
            ForEach(MainTab.allCases) { tab in
                Button {
                    guard selection != tab else { return }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(Theme.spring) { selection = tab }
                } label: {
                    Image(systemName: selection == tab ? tab.selectedIcon : tab.icon)
                        .font(.system(size: 18, weight: selection == tab ? .semibold : .regular))
                        .foregroundStyle(selection == tab ? Theme.textPrimary : Theme.textTertiary)
                        .frame(width: 72, height: 44)
                        .background {
                            if selection == tab {
                                Capsule().fill(Theme.composer)
                            }
                        }
                        .contentShape(Rectangle())
                        .accessibilityLabel(tab.title)
                }
                .buttonStyle(.pressable)
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 2)
    }
}

// MARK: - Shared header for tab pages

struct TabHeader<Trailing: View>: View {
    let title: String
    var openSidebar: () -> Void
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                CircleButton(icon: "line.3.horizontal", action: openSidebar)
                Spacer()
                trailing
            }
            Text(title)
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.leading, 6)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }
}

// MARK: - Projects tab

struct ProjectsTabView: View {
    @EnvironmentObject private var store: ChatStore
    @EnvironmentObject private var settings: AppSettings
    var openSidebar: () -> Void
    var openChats: () -> Void

    @State private var showNew = false
    @State private var openProject: ProjectRef?

    private struct ProjectRef: Identifiable { let id: UUID }

    var body: some View {
        VStack(spacing: 0) {
            TabHeader(title: tr("โปรเจกต์"), openSidebar: openSidebar) {
                CircleButton(icon: "plus") { showNew = true }
            }

            if store.projects.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(store.projects) { p in
                            Button {
                                openProject = ProjectRef(id: p.id)
                            } label: {
                                projectCard(p)
                            }
                            .buttonStyle(.pressable)
                        }
                    }
                    .padding(16)
                }
            }
        }
        .sheet(isPresented: $showNew) {
            ProjectEditorView(projectID: nil) { p in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    openProject = ProjectRef(id: p.id)
                }
            }
            .environmentObject(store)
            .environmentObject(settings)
            .preferredColorScheme(settings.appearance.colorScheme)
        }
        .sheet(item: $openProject) { ref in
            ProjectDetailView(
                projectID: ref.id,
                onNewChat: {
                    store.newChat(projectID: ref.id)
                    openChats()
                },
                onOpenChat: { id in
                    store.select(id)
                    openChats()
                }
            )
            .environmentObject(store)
            .environmentObject(settings)
            .preferredColorScheme(settings.appearance.colorScheme)
        }
    }

    private func projectCard(_ p: Project) -> some View {
        HStack(spacing: 14) {
            Text(p.emoji)
                .font(.system(size: 26))
                .frame(width: 52, height: 52)
                .background(Theme.userBubble, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(p.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(trf("%@ แชต · %@ ไฟล์", store.conversations(in: p.id).count, p.files.count))
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(14)
        .background(Theme.composer, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            Spacer()
            HStack(spacing: 12) {
                ForEach(Array(["calendar", "house", "folder.fill", "scribble", "graduationcap"].enumerated()), id: \.offset) { index, icon in
                    let center = index == 2
                    Image(systemName: icon)
                        .font(.system(size: center ? 28 : 24, weight: .regular))
                        .foregroundStyle(center ? Color.white : Theme.textTertiary)
                        .frame(width: 62, height: 62)
                        .background(center ? Theme.accent : Theme.composer,
                                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .opacity(index == 0 || index == 4 ? 0.5 : 1)
                }
            }
            Text(tr("สร้างโปรเจกต์แรกของคุณ"))
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, 6)
            Text(tr("รวมแชต คำสั่ง และไฟล์อ้างอิงของงานเดียวกันไว้ที่เดียว\nเหมาะกับงานใหญ่ที่ทำต่อเนื่อง"))
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 32)
            Button {
                showNew = true
            } label: {
                Text(tr("สร้างโปรเจกต์"))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.background)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 14)
                    .background(Theme.textPrimary, in: Capsule())
            }
            .buttonStyle(.pressable)
            .padding(.top, 6)
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Code tab (coming soon)

struct CodeTabView: View {
    var openSidebar: () -> Void
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 0) {
            TabHeader(title: "Code", openSidebar: openSidebar) {
                EmptyView()
            }
            Spacer()
            VStack(spacing: 14) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 72, height: 72)
                    .background(Theme.composer, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .scaleEffect(appeared ? 1 : 0.85)
                    .opacity(appeared ? 1 : 0)
                Text(tr("เร็วๆ นี้"))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .overlay(Capsule().stroke(Theme.accent.opacity(0.5), lineWidth: Theme.hairline))
                Text(tr("เขียนและรันโค้ดกับ Clay"))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(tr("พื้นที่สำหรับเขียนโปรเจกต์โค้ดแบบจริงจัง\nกำลังพัฒนาอยู่ อดใจรออีกนิดนะ"))
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.textSecondary)
            }
            .offset(y: appeared ? 0 : 10)
            Spacer()
            Spacer()
        }
        .onAppear {
            withAnimation(Theme.spring) { appeared = true }
        }
    }
}

// MARK: - Artifacts tab

struct ArtifactsTabView: View {
    @EnvironmentObject private var store: ChatStore
    var openSidebar: () -> Void

    private struct Item: Identifiable {
        let artifact: Artifact
        let conversationID: UUID
        let updatedAt: Date
        var id: String { conversationID.uuidString + artifact.id }
    }

    private struct Opened: Identifiable {
        let id = UUID()
        let versions: [Artifact]
    }

    @State private var opened: Opened?

    private var items: [Item] {
        store.sortedConversations.flatMap { c in
            ArtifactParser.latest(in: c.messages).map {
                Item(artifact: $0.artifact, conversationID: c.id, updatedAt: c.updatedAt)
            }
        }
    }

    var body: some View {
        let all = items
        VStack(spacing: 0) {
            TabHeader(title: "Artifacts", openSidebar: openSidebar) {
                EmptyView()
            }
            if all.isEmpty {
                Spacer()
                VStack(spacing: 12) {
                    Image(systemName: "square.on.square")
                        .font(.system(size: 30))
                        .foregroundStyle(Theme.textTertiary)
                    Text(tr("ยังไม่มี Artifact"))
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text(tr("ลองขอให้ Clay ทำหน้าเว็บ เกม หรือแผนภาพ\nงานที่สร้างจะมาอยู่ตรงนี้"))
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 16) {
                        ForEach(all) { item in
                            Button {
                                let conv = store.conversations.first { $0.id == item.conversationID }
                                let versions = ArtifactParser.versions(of: item.artifact.id, in: conv?.messages ?? [])
                                opened = Opened(versions: versions)
                            } label: {
                                card(item)
                            }
                            .buttonStyle(.pressable)
                        }
                    }
                    .padding(16)
                }
            }
        }
        .fullScreenCover(item: $opened) { o in
            ArtifactViewer(versions: o.versions, initialIndex: o.versions.count - 1)
        }
    }

    private func card(_ item: Item) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Theme.userBubble)
                Image(systemName: item.artifact.icon)
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(Theme.textTertiary)
            }
            .frame(height: 150)
            .padding(10)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.artifact.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text("\(item.artifact.typeLabel) · \(Self.relative(item.updatedAt))")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 18)
            .padding(.top, 4)
            .padding(.bottom, 16)
        }
        .background(Theme.composer, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Theme.composerBorder, lineWidth: Theme.hairline))
    }

    static func relative(_ date: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: L10n.language == .th ? "th_TH" : "en_US")
        f.unitsStyle = .short
        return f.localizedString(for: date, relativeTo: Date())
    }
}

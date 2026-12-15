import SwiftUI
import UIKit

struct SidebarView: View {
    @EnvironmentObject private var store: ChatStore
    @EnvironmentObject private var settings: AppSettings

    var close: () -> Void
    var openSettings: () -> Void
    var showChats: () -> Void = {}
    var openCodeSession: (UUID) -> Void = { _ in }
    @ObservedObject private var codeStore = CodeStore.shared

    @State private var search = ""
    @State private var renameID: UUID?
    @State private var renameText = ""
    @State private var showRename = false
    @State private var deleteID: UUID?
    @State private var showDelete = false
    @State private var showNewProject = false
    @State private var openProjectID: UUID?
    @State private var projectsExpanded = true
    @State private var showAll = false

    private var filtered: [Conversation] {
        let all = store.sortedConversations
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return all }
        return all.filter { c in
            c.title.lowercased().contains(q) || c.messages.contains { $0.text.lowercased().contains(q) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack {
                Text("Clay")
                    .font(.system(size: 30, weight: .regular, design: .serif))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                CircleButton(icon: "xmark", action: close)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 8)

            // List
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    let starred = filtered.filter { $0.isStarred }
                    let recent = filtered.filter { !$0.isStarred }
                    let shownRecent = showAll || !search.isEmpty ? recent : Array(recent.prefix(12))

                    if !starred.isEmpty {
                        sectionHeader(tr("ปักหมุด"))
                        ForEach(starred) { row($0) }
                    }
                    if !recent.isEmpty {
                        sectionHeader(tr("ล่าสุด"))
                        ForEach(shownRecent) { row($0) }
                        if shownRecent.count < recent.count {
                            Button {
                                withAnimation(Theme.spring) { showAll = true }
                            } label: {
                                Text(tr("แสดงเพิ่ม"))
                                    .font(.body)
                                    .foregroundStyle(Theme.textTertiary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 12)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    let codeSessions = codeStore.visible.filter { search.isEmpty || $0.title.lowercased().contains(search.lowercased()) }
                    if !codeSessions.isEmpty {
                        sectionHeader("Code")
                        ForEach(codeSessions.prefix(6)) { s in
                            Button {
                                openCodeSession(s.id)
                                close()
                            } label: {
                                HStack(spacing: 8) {
                                    Text(s.title)
                                        .font(.body)
                                        .foregroundStyle(Theme.textPrimary.opacity(0.85))
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                    if codeStore.isRunning(s.id) {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                                            .font(.system(size: 12))
                                            .foregroundStyle(Theme.textTertiary)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.pressable)
                        }
                    }
                    if filtered.isEmpty {
                        Text(search.isEmpty ? tr("ยังไม่มีแชต") : tr("ไม่พบแชตที่ค้นหา"))
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                            .padding(16)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 90)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .overlay(alignment: .bottom) {
            // Bottom bar: settings · search · new chat
            HStack(spacing: 10) {
                CircleButton(icon: "gearshape", action: openSettings)
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Theme.textTertiary)
                    TextField(tr("ค้นหา"), text: $search)
                        .textInputAutocapitalization(.never)
                    if !search.isEmpty {
                        Button { search = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.textTertiary)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(Theme.composer, in: Capsule())
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    store.newChat()
                    showChats()
                    close()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.black)
                        .frame(width: 44, height: 44)
                        .background(Color(UIColor(hex: 0xF2F1ED)), in: Circle())
                }
                .buttonStyle(.pressable)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .padding(.top, 10)
            .background(
                LinearGradient(colors: [Theme.sidebar.opacity(0), Theme.sidebar], startPoint: .top, endPoint: .center)
                    .ignoresSafeArea()
            )
        }
        .background(Theme.sidebar.ignoresSafeArea())
        .sheet(isPresented: $showNewProject) {
            ProjectEditorView(projectID: nil) { project in
                // Wait for the editor sheet to close before opening the project page.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    openProjectID = project.id
                }
            }
            .environmentObject(store)
            .environmentObject(settings)
            .preferredColorScheme(settings.appearance.colorScheme)
        }
        .sheet(item: Binding(
            get: { openProjectID.map { ProjectSheetID(id: $0) } },
            set: { openProjectID = $0?.id }
        )) { item in
            ProjectDetailView(
                projectID: item.id,
                onNewChat: {
                    store.newChat(projectID: item.id)
                    showChats()
                    close()
                },
                onOpenChat: { chatID in
                    store.select(chatID)
                    showChats()
                    close()
                }
            )
            .environmentObject(store)
            .environmentObject(settings)
            .preferredColorScheme(settings.appearance.colorScheme)
        }
        .alert(tr("เปลี่ยนชื่อแชต"), isPresented: $showRename) {
            TextField(tr("ชื่อแชต"), text: $renameText)
            Button(tr("บันทึก")) {
                if let id = renameID { store.rename(id, to: renameText) }
            }
            Button(tr("ยกเลิก"), role: .cancel) {}
        }
        .confirmationDialog(tr("ลบแชตนี้?"), isPresented: $showDelete, titleVisibility: .visible) {
            Button(tr("ลบ"), role: .destructive) {
                if let id = deleteID { store.delete(id) }
            }
            Button(tr("ยกเลิก"), role: .cancel) {}
        } message: {
            Text(tr("ลบแล้วกู้คืนไม่ได้"))
        }
    }

    private var initials: String {
        let name = settings.userName.trimmingCharacters(in: .whitespaces)
        guard let first = name.first else { return "M" }
        return String(first).uppercased()
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Theme.textTertiary)
            .padding(.horizontal, 12)
            .padding(.top, 18)
            .padding(.bottom, 4)
    }

    private func row(_ c: Conversation) -> some View {
        let selected = c.id == store.currentID
        return Button {
            store.select(c.id)
            showChats()
            close()
        } label: {
            HStack(spacing: 8) {
                if let p = store.project(c.projectID) {
                    Text(p.emoji).font(.system(size: 13))
                }
                if c.isStarred {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.accent)
                }
                Text(c.title)
                    .font(.body)
                    .foregroundStyle(selected ? Theme.textPrimary : Theme.textPrimary.opacity(0.85))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .background(selected ? Theme.userBubble : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .contextMenu {
            Button {
                store.toggleStar(c.id)
            } label: {
                Label(c.isStarred ? tr("เลิกปักหมุด") : tr("ปักหมุด"), systemImage: c.isStarred ? "pin.slash" : "pin")
            }
            Button {
                renameID = c.id
                renameText = c.title
                showRename = true
            } label: {
                Label(tr("เปลี่ยนชื่อ"), systemImage: "pencil")
            }
            if !store.projects.isEmpty {
                Menu {
                    ForEach(store.projects) { p in
                        Button {
                            store.move(c.id, to: p.id)
                        } label: {
                            if c.projectID == p.id {
                                Label("\(p.emoji) \(p.name)", systemImage: "checkmark")
                            } else {
                                Text("\(p.emoji) \(p.name)")
                            }
                        }
                    }
                    if c.projectID != nil {
                        Divider()
                        Button {
                            store.move(c.id, to: nil)
                        } label: {
                            Label(tr("เอาออกจากโปรเจกต์"), systemImage: "folder.badge.minus")
                        }
                    }
                } label: {
                    Label(tr("ย้ายไปโปรเจกต์"), systemImage: "folder")
                }
            }
            Button(role: .destructive) {
                deleteID = c.id
                showDelete = true
            } label: {
                Label(tr("ลบ"), systemImage: "trash")
            }
        }
    }

    // MARK: Projects

    private var projectsSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { projectsExpanded.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Text(tr("โปรเจกต์"))
                            .font(.caption2.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .rotationEffect(.degrees(projectsExpanded ? 90 : 0))
                    }
                    .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    showNewProject = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 28, height: 24)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 4)

            if projectsExpanded {
                if store.projects.isEmpty {
                    Button {
                        showNewProject = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "folder.badge.plus")
                                .foregroundStyle(Theme.accent)
                            Text(tr("สร้างโปรเจกต์แรก"))
                                .font(.subheadline)
                                .foregroundStyle(Theme.textPrimary)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                ForEach(store.projects) { p in
                    Button {
                        openProjectID = p.id
                    } label: {
                        HStack(spacing: 10) {
                            Text(p.emoji).font(.system(size: 16))
                            Text(p.name)
                                .font(.subheadline)
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Text("\(store.conversations(in: p.id).count)")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .background(store.activeProject?.id == p.id ? Theme.userBubble.opacity(0.6) : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct ProjectSheetID: Identifiable {
    let id: UUID
}

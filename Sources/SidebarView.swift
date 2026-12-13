import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var store: ChatStore
    @EnvironmentObject private var settings: AppSettings

    var close: () -> Void
    var openSettings: () -> Void

    @State private var search = ""
    @State private var renameID: UUID?
    @State private var renameText = ""
    @State private var showRename = false
    @State private var deleteID: UUID?
    @State private var showDelete = false
    @State private var showNewProject = false
    @State private var openProjectID: UUID?
    @State private var projectsExpanded = true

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
                    .font(.system(size: 24, weight: .regular, design: .serif))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 36, height: 36)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            // New chat
            Button {
                store.newChat()
                close()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.textPrimary)
                    Text("แชตใหม่")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .buttonStyle(.plain)

            // Search
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.textSecondary)
                TextField("ค้นหาแชต", text: $search)
                    .textInputAutocapitalization(.never)
                if !search.isEmpty {
                    Button { search = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            .padding(10)
            .background(Theme.background)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            // List
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if search.isEmpty {
                        projectsSection
                    }

                    let starred = filtered.filter { $0.isStarred }
                    let recent = filtered.filter { !$0.isStarred }

                    if !starred.isEmpty {
                        sectionHeader("ติดดาว")
                        ForEach(starred) { row($0) }
                    }
                    if !recent.isEmpty {
                        sectionHeader("ล่าสุด")
                        ForEach(recent) { row($0) }
                    }
                    if filtered.isEmpty {
                        Text(search.isEmpty ? "ยังไม่มีแชต" : "ไม่พบแชตที่ค้นหา")
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                            .padding(16)
                    }
                }
                .padding(.horizontal, 8)
            }

            Divider().overlay(Theme.divider)

            // Footer
            Button(action: openSettings) {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(Theme.accent)
                        Text(initials)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 34, height: 34)
                    Text(settings.userName.isEmpty ? "ตั้งค่า" : settings.userName)
                        .font(.body)
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Image(systemName: "gearshape")
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .buttonStyle(.plain)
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
                    close()
                },
                onOpenChat: { chatID in
                    store.select(chatID)
                    close()
                }
            )
            .environmentObject(store)
            .environmentObject(settings)
            .preferredColorScheme(settings.appearance.colorScheme)
        }
        .alert("เปลี่ยนชื่อแชต", isPresented: $showRename) {
            TextField("ชื่อแชต", text: $renameText)
            Button("บันทึก") {
                if let id = renameID { store.rename(id, to: renameText) }
            }
            Button("ยกเลิก", role: .cancel) {}
        }
        .confirmationDialog("ลบแชตนี้?", isPresented: $showDelete, titleVisibility: .visible) {
            Button("ลบ", role: .destructive) {
                if let id = deleteID { store.delete(id) }
            }
            Button("ยกเลิก", role: .cancel) {}
        } message: {
            Text("ลบแล้วกู้คืนไม่ได้")
        }
    }

    private var initials: String {
        let name = settings.userName.trimmingCharacters(in: .whitespaces)
        guard let first = name.first else { return "M" }
        return String(first).uppercased()
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Theme.textTertiary)
            .textCase(.uppercase)
            .padding(.horizontal, 10)
            .padding(.top, 16)
            .padding(.bottom, 4)
    }

    private func row(_ c: Conversation) -> some View {
        let selected = c.id == store.currentID
        return Button {
            store.select(c.id)
            close()
        } label: {
            HStack(spacing: 8) {
                if let p = store.project(c.projectID) {
                    Text(p.emoji).font(.system(size: 13))
                }
                if c.isStarred {
                    Image(systemName: "star.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.accent)
                }
                Text(c.title)
                    .font(.subheadline)
                    .foregroundStyle(selected ? Theme.textPrimary : Theme.textPrimary.opacity(0.85))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(selected ? Theme.userBubble : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .contextMenu {
            Button {
                store.toggleStar(c.id)
            } label: {
                Label(c.isStarred ? "เลิกติดดาว" : "ติดดาว", systemImage: c.isStarred ? "star.slash" : "star")
            }
            Button {
                renameID = c.id
                renameText = c.title
                showRename = true
            } label: {
                Label("เปลี่ยนชื่อ", systemImage: "pencil")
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
                            Label("เอาออกจากโปรเจกต์", systemImage: "folder.badge.minus")
                        }
                    }
                } label: {
                    Label("ย้ายไปโปรเจกต์", systemImage: "folder")
                }
            }
            Button(role: .destructive) {
                deleteID = c.id
                showDelete = true
            } label: {
                Label("ลบ", systemImage: "trash")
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
                        Text("โปรเจกต์")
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
                            Text("สร้างโปรเจกต์แรก")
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

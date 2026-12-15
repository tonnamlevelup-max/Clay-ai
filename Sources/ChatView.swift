import SwiftUI
import UIKit

struct ChatView: View {
    @EnvironmentObject private var store: ChatStore
    @EnvironmentObject private var settings: AppSettings

    var openSidebar: () -> Void
    var openSettings: () -> Void

    @State private var input = ""
    @State private var pendingImages: [ImageAttachment] = []
    @State private var pendingFiles: [FileAttachment] = []
    @State private var showRename = false
    @State private var renameText = ""
    @State private var confirmDelete = false
    @State private var openArtifact: ArtifactRef?
    @State private var showArtifactList = false
    @State private var isAtBottom = true
    @State private var heartBurst = 0
    @State private var activeSkill: Skill?
    @State private var findActive = false
    @State private var findQuery = ""
    @State private var findIndex = 0
    @State private var showVoiceMode = false
    @ObservedObject private var actions = AppActions.shared

    private func findMatches(_ conv: Conversation) -> [UUID] {
        let q = findQuery.trimmingCharacters(in: .whitespaces).lowercased()
        guard findActive, !q.isEmpty else { return [] }
        return conv.messages.filter { !$0.isHidden && $0.text.lowercased().contains(q) }.map { $0.id }
    }

    /// Text after "/" while the user is typing a skill command.
    private var slashQuery: String? {
        guard input.hasPrefix("/"), !input.contains(" "), !input.contains("\n") else { return nil }
        return String(input.dropFirst())
    }

    private var chatTheme: ChatTheme { store.current?.chatTheme ?? .clay }
    @State private var editingMessage: ChatMessage?
    @State private var editText = ""

    var body: some View {
        VStack(spacing: 0) {
            header

            if let conv = store.current, !conv.messages.isEmpty {
                messageList(conv)
            } else if store.isIncognitoActive {
                IncognitoEmptyView()
                    .transition(.opacity)
            } else {
                EmptyStateView(onSuggestion: { input = $0 })
                    .transition(.opacity)
            }

            if let q = slashQuery {
                let matches = store.skillMatches(q)
                if !matches.isEmpty {
                    SkillSuggestionList(skills: matches) { picked in
                        withAnimation(Theme.spring) {
                            activeSkill = picked
                            input = ""
                        }
                    }
                    .padding(.bottom, 6)
                }
            }

            ClipboardChip(input: $input)

            ComposerView(text: $input, images: $pendingImages, files: $pendingFiles, skill: $activeSkill, onSend: send,
                         onVoiceMode: { showVoiceMode = true })
        }
        .background(ChatBackground(theme: chatTheme))
        .overlay(alignment: .top) {
            if let toast = store.memoryToast {
                HStack(spacing: 6) {
                    Image(systemName: "brain")
                        .font(.system(size: 12, weight: .semibold))
                    Text(toast)
                        .font(.footnote.weight(.medium))
                }
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Capsule().fill(Theme.composer))
                .overlay(Capsule().stroke(Theme.composerBorder, lineWidth: 0.5))
                .padding(.top, 64)
                .transition(.move(edge: .top).combined(with: .opacity))
                .allowsHitTesting(false)
            }
        }
        .overlay { BrowserPanel() }
        .fullScreenCover(isPresented: $showVoiceMode) {
            VoiceLauncher(onSend: { text, frame in
                if let frame, let att = ImageStore.save(imageData: frame) {
                    pendingImages.append(att)
                }
                input = text
                send()
            })
            .environmentObject(store)
            .environmentObject(settings)
            .preferredColorScheme(settings.appearance.colorScheme)
        }
        .onChange(of: store.currentID) {
            findActive = false
            findQuery = ""
        }
        .onChange(of: actions.pending) { consumeAction() }
        .onAppear {
            store.fallbackSettings = settings
            let chatStore = store
            AgentExecutor.shared.chatSearcher = { [weak chatStore] query in
                chatStore?.searchChats(query) ?? (report: "Not available", count: 0)
            }
            AgentExecutor.shared.imageFinder = { [weak chatStore] messageID in
                chatStore?.recentImages(before: messageID) ?? []
            }
            consumeAction()
        }
        .sheet(item: $store.composeRequest) { request in
            MessageComposeView(request: request)
                .ignoresSafeArea()
        }
        .overlay(HeartBurst(trigger: heartBurst))
        .environment(\.chatTheme, chatTheme)
        .sheet(item: $editingMessage) { msg in
            EditMessageSheet(text: $editText) {
                store.edit(messageID: msg.id, newText: editText, settings: settings)
                editingMessage = nil
            }
            .environmentObject(settings)
            .preferredColorScheme(settings.appearance.colorScheme)
        }
        .alert(tr("เปลี่ยนชื่อแชต"), isPresented: $showRename) {
            TextField(tr("ชื่อแชต"), text: $renameText)
            Button(tr("บันทึก")) {
                if let id = store.currentID { store.rename(id, to: renameText) }
            }
            Button(tr("ยกเลิก"), role: .cancel) {}
        }
        .fullScreenCover(item: $openArtifact) { ref in
            let versions = ArtifactParser.versions(of: ref.artifactID, in: store.current?.messages ?? [])
            ArtifactViewer(versions: versions,
                           initialIndex: versions.lastIndex(where: { $0.content == ref.content }) ?? versions.count - 1)
                .preferredColorScheme(settings.appearance.colorScheme)
        }
        .sheet(isPresented: $showArtifactList) {
            ArtifactListView(messages: store.current?.messages ?? [])
                .preferredColorScheme(settings.appearance.colorScheme)
        }
        .confirmationDialog(tr("ลบแชตนี้?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(tr("ลบ"), role: .destructive) {
                if let id = store.currentID { store.delete(id) }
            }
            Button(tr("ยกเลิก"), role: .cancel) {}
        } message: {
            Text(tr("ลบแล้วกู้คืนไม่ได้"))
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            CircleButton(icon: "line.3.horizontal", action: openSidebar)
            Spacer()
            if store.isIncognitoActive {
                CircleButton(icon: "xmark") {
                    withAnimation(Theme.spring) { store.setIncognito(false) }
                }
                .transition(.scale.combined(with: .opacity))
            } else if let conv = store.current {
                HStack(spacing: 0) {
                    Button {
                        startNewChat()
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                            .frame(width: 48, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    chatMenu(conv)
                }
                .background(Theme.composer, in: Capsule())
                .transition(.scale.combined(with: .opacity))
            } else {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(Theme.spring) { store.setIncognito(true) }
                } label: {
                    GhostIcon(filled: false)
                        .frame(width: 17, height: 19)
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 36, height: 36)
                        .background(Theme.composer, in: Circle())
                }
                .buttonStyle(.pressable)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 6)
        .animation(Theme.spring, value: store.currentID)
    }

    private func chatMenu(_ conv: Conversation) -> some View {
        Menu {
            Button {
                store.toggleStar(conv.id)
            } label: {
                Label(conv.isStarred ? tr("เลิกปักหมุด") : tr("ปักหมุด"), systemImage: conv.isStarred ? "pin.slash" : "pin")
            }
            Divider()
            ShareLink(item: conv.markdown) {
                Label(tr("แชร์"), systemImage: "square.and.arrow.up")
            }
            Button {
                withAnimation(Theme.spring) { findActive = true }
            } label: {
                Label(tr("ค้นหาในแชต"), systemImage: "magnifyingglass")
            }
            Button {
                renameText = conv.title
                showRename = true
            } label: {
                Label(tr("เปลี่ยนชื่อ"), systemImage: "pencil")
            }
            Menu {
                ForEach(ChatTheme.allCases) { theme in
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.easeInOut(duration: 0.4)) {
                            store.setTheme(theme, for: conv.id)
                        }
                    } label: {
                        if conv.chatTheme == theme {
                            Label("\(theme.label) · \(theme.subtitle)", systemImage: "checkmark")
                        } else {
                            Label("\(theme.label) · \(theme.subtitle)", systemImage: theme.symbol)
                        }
                    }
                }
            } label: {
                Label(tr("ธีมแชต"), systemImage: "paintpalette")
            }
            if ArtifactParser.containsArtifacts(conv.messages) {
                Button {
                    showArtifactList = true
                } label: {
                    Label(tr("Artifacts ในแชตนี้"), systemImage: "square.on.square")
                }
            }
            if !store.projects.isEmpty {
                Menu {
                    ForEach(store.projects) { p in
                        Button {
                            store.move(conv.id, to: p.id)
                        } label: {
                            if conv.projectID == p.id {
                                Label("\(p.emoji) \(p.name)", systemImage: "checkmark")
                            } else {
                                Text("\(p.emoji) \(p.name)")
                            }
                        }
                    }
                    if conv.projectID != nil {
                        Divider()
                        Button {
                            store.move(conv.id, to: nil)
                        } label: {
                            Label(tr("เอาออกจากโปรเจกต์"), systemImage: "folder.badge.minus")
                        }
                    }
                } label: {
                    Label(tr("ย้ายไปโปรเจกต์"), systemImage: "folder")
                }
            }
            Divider()
            Button(role: .destructive) {
                confirmDelete = true
            } label: {
                Label(tr("ลบ"), systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 48, height: 36)
                .contentShape(Rectangle())
        }
    }

    private func highlight(for id: UUID, in conv: Conversation) -> FindHighlight {
        let matches = findMatches(conv)
        guard let pos = matches.firstIndex(of: id) else { return .none }
        return pos == min(findIndex, matches.count - 1) ? .current : .match
    }

    private func findBar(_ conv: Conversation, proxy: ScrollViewProxy) -> some View {
        let matches = findMatches(conv)
        return HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.textTertiary)
                TextField(tr("ค้นหาในแชต"), text: $findQuery)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit { jump(matches, by: 1, proxy: proxy) }
                if !findQuery.isEmpty {
                    Text(matches.isEmpty ? "0" : "\(min(findIndex, matches.count - 1) + 1)/\(matches.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(Theme.composer, in: Capsule())

            Button { jump(matches, by: -1, proxy: proxy) } label: {
                Image(systemName: "chevron.up").frame(width: 34, height: 40)
            }
            .disabled(matches.isEmpty)
            Button { jump(matches, by: 1, proxy: proxy) } label: {
                Image(systemName: "chevron.down").frame(width: 34, height: 40)
            }
            .disabled(matches.isEmpty)
            Button(tr("เสร็จ")) {
                withAnimation(Theme.spring) {
                    findActive = false
                    findQuery = ""
                }
            }
            .font(.subheadline.weight(.semibold))
        }
        .foregroundStyle(Theme.textPrimary)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(.bar)
        .onChange(of: findQuery) {
            findIndex = 0
            let m = findMatches(conv)
            if let first = m.first {
                withAnimation(Theme.spring) { proxy.scrollTo(first, anchor: .center) }
            }
        }
    }

    private func jump(_ matches: [UUID], by step: Int, proxy: ScrollViewProxy) {
        guard !matches.isEmpty else { return }
        findIndex = (min(findIndex, matches.count - 1) + step + matches.count) % matches.count
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(Theme.spring) { proxy.scrollTo(matches[findIndex], anchor: .center) }
    }

    /// Runs a pending Siri / Shortcuts / widget / link action.
    private func consumeAction() {
        guard let action = actions.pending else { return }
        actions.pending = nil
        switch action {
        case .newChat:
            startNewChat()
        case .voice:
            startNewChat()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showVoiceMode = true }
        case .ask(let text):
            startNewChat()
            input = text
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { send() }
        case .type:
            startNewChat()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { AppActions.shared.focusComposer += 1 }
        case .last:
            if let latest = store.conversations.filter({ !$0.isIncognito && !$0.messages.isEmpty })
                .max(by: { $0.updatedAt < $1.updatedAt }) {
                store.select(latest.id)
            } else {
                startNewChat()
            }
        case .shared:
            guard let shared = SharedInbox.take() else { return }
            startNewChat()
            input = shared.text
            pendingImages = shared.images.compactMap { ImageStore.save(imageData: $0) }
            var problems: [String] = []
            for blob in shared.files {
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    .appendingPathComponent(blob.name)
                do {
                    try FileManager.default.createDirectory(at: tmp.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try blob.data.write(to: tmp)
                    pendingFiles.append(try FileStore.importFile(at: tmp))
                } catch {
                    problems.append(error.localizedDescription)
                }
            }
            if !problems.isEmpty { print("Share import:", problems) }
        }
    }

    private func startNewChat() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        store.newChat(projectID: store.current?.projectID)
        Speaker.shared.stop()
        input = ""
        pendingImages = []
        pendingFiles = []
    }

    // MARK: Messages

    private func messageList(_ conv: Conversation) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    ForEach(conv.messages.filter { !$0.isHidden }) { msg in
                        MessageView(
                            message: msg,
                            isStreaming: store.streamingMessageID == msg.id,
                            isLast: msg.id == conv.messages.last(where: { !$0.isHidden })?.id,
                            canAct: !store.isStreaming,
                            onRegenerate: {
                                haptic()
                                store.regenerate(settings: settings)
                            },
                            onEdit: {
                                editText = msg.text
                                editingMessage = msg
                            },
                            onOpenArtifact: { artifact in
                                openArtifact = ArtifactRef(artifactID: artifact.id, content: artifact.content)
                            },
                            skillLabel: store.skill(msg.skillID).map { "\($0.emoji) \($0.name)" },
                            onReact: { reaction in
                                withAnimation(Theme.spring) {
                                    store.setReaction(reaction, message: msg.id, in: conv.id)
                                }
                            },
                            onSelectVariant: { index in
                                withAnimation(Theme.quick) {
                                    store.selectVariant(index, message: msg.id)
                                }
                            },
                            findHighlight: highlight(for: msg.id, in: conv)
                        )
                        .id(msg.id)
                        .transition(.rise)
                    }
                    if !store.isStreaming {
                        Text(tr("Clay เป็น AI และอาจผิดพลาดได้ ควรตรวจสอบข้อมูลสำคัญ"))
                            .font(.caption)
                            .foregroundStyle(Theme.textTertiary)
                            .padding(.top, -6)
                            .transition(.opacity)
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("bottom")
                        .onAppear { isAtBottom = true }
                        .onDisappear { isAtBottom = false }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 16)
                .animation(Theme.spring, value: conv.messages.count)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .top) {
                if findActive {
                    findBar(conv, proxy: proxy)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .overlay(alignment: .bottom) {
                if !isAtBottom {
                    Button {
                        if settings.haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                        withAnimation(.easeOut(duration: 0.3)) {
                            proxy.scrollTo("bottom", anchor: .bottom)
                        }
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .frame(width: 42, height: 42)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().stroke(Theme.composerBorder, lineWidth: Theme.hairline))
                            .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 10)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.2), value: isAtBottom)
            .onAppear {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            .onChange(of: conv.id) {
                isAtBottom = true
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            .onChange(of: conv.messages.count) {
                // A new message (yours or the reply) always brings you to the bottom.
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
            .onChange(of: conv.messages.last?.text.count ?? 0) {
                // While streaming, only follow the text if you're already at the bottom.
                if isAtBottom {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
        }
    }

    // MARK: Actions

    private func send() {
        let text = input
        let images = pendingImages
        let files = pendingFiles
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty || !files.isEmpty else { return }
        haptic()
        SoundFX.shared.play(.send)
        if chatTheme == .love { heartBurst += 1 }
        input = ""
        pendingImages = []
        pendingFiles = []
        let skillID = activeSkill?.id
        activeSkill = nil
        store.send(text: text, images: images, files: files, skillID: skillID, settings: settings)

        // The Thai keyboard (and autocorrect) can commit its unfinished word right after we clear
        // the field, which puts the sent text back. Clear again once the keyboard has settled.
        for delay in [0.0, 0.08, 0.25] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                let leftover = input.trimmingCharacters(in: .whitespacesAndNewlines)
                if !leftover.isEmpty && text.contains(leftover) {
                    input = ""
                }
            }
        }
    }

    private func haptic() {
        if settings.haptics {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }
}

// MARK: - Empty state

struct EmptyStateView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var store: ChatStore
    var onSuggestion: (String) -> Void
    @State private var appeared = false

    private var greeting: String {
        let days = [tr("อาทิตย์"), tr("จันทร์"), tr("อังคาร"), tr("พุธ"), tr("พฤหัสบดี"), tr("ศุกร์"), tr("เสาร์")]
        let weekday = Calendar.current.component(.weekday, from: Date())
        let base = tr("สุขสันต์วัน") + days[max(0, min(6, weekday - 1))]
        let name = settings.userName.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? base : "\(base), \(name)"
    }

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            if FX.enabled {
                TimeOfDayScene(size: 58)
                    .opacity(appeared ? 1 : 0)
                    .scaleEffect(appeared ? 1 : 0.85)
            } else {
                ClayMark(size: 54, progress: appeared ? 1 : 0.2, dot: appeared)
                    .frame(width: 54, height: 54)
                    .foregroundStyle(Theme.accent)
                    .colorMultiply(Theme.accent)
                    .opacity(appeared ? 1 : 0)
            }
            Text(greeting)
                .font(.system(size: 30, weight: .regular, design: .serif))
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 8)
            if let project = store.activeProject {
                Text("\(project.emoji)  \(project.name)")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .overlay(Capsule().stroke(Theme.composerBorder, lineWidth: Theme.hairline))
                    .opacity(appeared ? 1 : 0)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.7)) { appeared = true }
        }
    }
}

struct IncognitoEmptyView: View {
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 12) {
            Spacer()
            GhostIcon(filled: true)
                .frame(width: 40, height: 46)
                .foregroundStyle(Theme.textPrimary)
                .scaleEffect(appeared ? 1 : 0.7)
                .opacity(appeared ? 1 : 0)
            Text(tr("แชตไม่ระบุตัวตน"))
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, 6)
            Text(tr("แชตนี้จะไม่ถูกบันทึกในประวัติ ไม่ถูกใช้ในความจำ\nและจะหายไปเมื่อคุณออกจากแชต"))
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 32)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.6)) { appeared = true }
        }
    }
}

/// A simple ghost drawn with shapes (rounded head, wavy hem, two eyes).
struct GhostIcon: View {
    var filled: Bool

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                if filled {
                    GhostShape().fill(.foreground)
                    eyes(w: w, h: h).foregroundStyle(Theme.background)
                } else {
                    GhostShape().stroke(.foreground, style: StrokeStyle(lineWidth: max(1.5, w * 0.1), lineJoin: .round))
                    eyes(w: w, h: h)
                }
            }
        }
    }

    private func eyes(w: CGFloat, h: CGFloat) -> some View {
        HStack(spacing: w * 0.18) {
            Circle().frame(width: w * 0.16, height: w * 0.16)
            Circle().frame(width: w * 0.16, height: w * 0.16)
        }
        .position(x: w / 2, y: h * 0.42)
    }
}

struct GhostShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width
        let h = rect.height
        let r = w / 2
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + h))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r,
                 startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + h))
        let bump = w / 3
        for i in 0..<3 {
            let startX = rect.maxX - bump * CGFloat(i)
            p.addQuadCurve(to: CGPoint(x: startX - bump, y: rect.minY + h),
                           control: CGPoint(x: startX - bump / 2, y: rect.minY + h - h * 0.2))
        }
        p.closeSubpath()
        return p
    }
}

// MARK: - Edit sheet

struct EditMessageSheet: View {
    @Binding var text: String
    var onSubmit: () -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .focused($focused)
                .padding(12)
                .scrollContentBackground(.hidden)
                .background(Theme.background)
                .navigationTitle(tr("แก้ไขข้อความ"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(tr("ยกเลิก")) { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(tr("ส่ง")) { onSubmit() }
                            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }
}

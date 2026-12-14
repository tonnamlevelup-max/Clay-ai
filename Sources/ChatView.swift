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

    private var chatTheme: ChatTheme { store.current?.chatTheme ?? .clay }
    @State private var editingMessage: ChatMessage?
    @State private var editText = ""

    var body: some View {
        VStack(spacing: 0) {
            header

            if let conv = store.current, !conv.messages.isEmpty {
                messageList(conv)
            } else {
                EmptyStateView(onSuggestion: { input = $0 })
            }

            ComposerView(text: $input, images: $pendingImages, files: $pendingFiles, onSend: send)
        }
        .background(ChatBackground(theme: chatTheme))
        .overlay(HeartBurst(trigger: heartBurst))
        .environment(\.chatTheme, chatTheme)
        .overlay(alignment: .top) {
            if let note = store.memoryToast {
                HStack(spacing: 8) {
                    Image(systemName: "brain.head.profile")
                        .foregroundStyle(Theme.accent)
                    Text("จำไว้แล้ว: \(note)")
                        .font(.footnote)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().stroke(Theme.composerBorder, lineWidth: Theme.hairline))
                .shadow(color: .black.opacity(0.1), radius: 6, y: 2)
                .padding(.top, 52)
                .padding(.horizontal, 20)
                .transition(.move(edge: .top).combined(with: .opacity))
                .onTapGesture { store.memoryToast = nil }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: store.memoryToast)
        .sheet(item: $editingMessage) { msg in
            EditMessageSheet(text: $editText) {
                store.edit(messageID: msg.id, newText: editText, settings: settings)
                editingMessage = nil
            }
            .environmentObject(settings)
            .preferredColorScheme(settings.appearance.colorScheme)
        }
        .alert("เปลี่ยนชื่อแชต", isPresented: $showRename) {
            TextField("ชื่อแชต", text: $renameText)
            Button("บันทึก") {
                if let id = store.currentID { store.rename(id, to: renameText) }
            }
            Button("ยกเลิก", role: .cancel) {}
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
        .confirmationDialog("ลบแชตนี้?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("ลบ", role: .destructive) {
                if let id = store.currentID { store.delete(id) }
            }
            Button("ยกเลิก", role: .cancel) {}
        } message: {
            Text("ลบแล้วกู้คืนไม่ได้")
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 4) {
            Button(action: openSidebar) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 44, height: 44)
            }

            Spacer()

            VStack(spacing: 1) {
                if let conv = store.current {
                    Menu {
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
                            Label("ธีมแชต", systemImage: "paintpalette")
                        }
                        Divider()
                        if ArtifactParser.containsArtifacts(conv.messages) {
                            Button {
                                showArtifactList = true
                            } label: {
                                Label("Artifacts ในแชตนี้", systemImage: "square.stack.3d.up")
                            }
                        }
                        ShareLink(item: conv.markdown) {
                            Label("แชร์บทสนทนา", systemImage: "square.and.arrow.up")
                        }
                        Button {
                            UIPasteboard.general.string = conv.markdown
                        } label: {
                            Label("คัดลอกทั้งหมด", systemImage: "doc.on.doc")
                        }
                        Button {
                            store.toggleStar(conv.id)
                        } label: {
                            Label(conv.isStarred ? "เลิกติดดาว" : "ติดดาว", systemImage: conv.isStarred ? "star.slash" : "star")
                        }
                        Button {
                            renameText = conv.title
                            showRename = true
                        } label: {
                            Label("เปลี่ยนชื่อ", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            Label("ลบแชต", systemImage: "trash")
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(conv.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Theme.textTertiary)
                        }
                    }
                } else {
                    Text(settings.currentModel.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                }
                if let project = store.activeProject {
                    Text("\(project.emoji) \(project.name)")
                        .font(.caption2)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            Button {
                // Stay in the same project when starting a new chat from a project chat.
                store.newChat(projectID: store.current?.projectID)
                Speaker.shared.stop()
                input = ""
                pendingImages = []
                pendingFiles = []
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 44, height: 44)
            }
            .disabled(store.current == nil)
            .opacity(store.current == nil ? 0.35 : 1)
        }
        .padding(.horizontal, 6)
    }

    // MARK: Messages

    private func messageList(_ conv: Conversation) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    ForEach(conv.messages) { msg in
                        MessageView(
                            message: msg,
                            isStreaming: store.streamingMessageID == msg.id,
                            isLast: msg.id == conv.messages.last?.id,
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
                            onReact: { reaction in
                                withAnimation(Theme.spring) {
                                    store.setReaction(reaction, message: msg.id, in: conv.id)
                                }
                            }
                        )
                        .id(msg.id)
                        .transition(.rise)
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
        if chatTheme == .love { heartBurst += 1 }
        input = ""
        pendingImages = []
        pendingFiles = []
        store.send(text: text, images: images, files: files, settings: settings)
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

    private var greeting: (String, String) {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return ("สวัสดีตอนเช้า", "sun.horizon.fill")
        case 12..<17: return ("สวัสดีตอนบ่าย", "sun.max.fill")
        case 17..<21: return ("สวัสดีตอนเย็น", "sunset.fill")
        default: return ("ดึกแล้วนะ", "moon.stars.fill")
        }
    }

    struct Suggestion: Hashable {
        let icon: String
        let title: String
        let prompt: String
    }

    static let suggestions: [Suggestion] = [
        Suggestion(icon: "lightbulb", title: "ช่วยคิดไอเดีย", prompt: "ช่วยคิดไอเดียชื่อร้านกาแฟเก๋ๆ 10 ชื่อ"),
        Suggestion(icon: "doc.text", title: "สรุปให้หน่อย", prompt: "ช่วยสรุปเนื้อหาต่อไปนี้ให้สั้นและเข้าใจง่าย:\n"),
        Suggestion(icon: "chevron.left.forwardslash.chevron.right", title: "เขียนโค้ด", prompt: "เขียนฟังก์ชัน Python สำหรับ "),
        Suggestion(icon: "character.book.closed", title: "แปลภาษา", prompt: "แปลเป็นภาษาอังกฤษให้หน่อย: ")
    ]

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 14) {
                Image(systemName: greeting.1)
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(Theme.accent)
                    .symbolRenderingMode(.hierarchical)
                    .opacity(appeared ? 1 : 0)
                    .scaleEffect(appeared ? 1 : 0.8)
                Text(settings.userName.isEmpty ? greeting.0 : "\(greeting.0), \(settings.userName)")
                    .font(.system(size: 30, weight: .regular, design: .serif))
                    .foregroundStyle(Theme.textPrimary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared ? 0 : 10)
                if let project = store.activeProject {
                    Text("\(project.emoji)  \(project.name)")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .overlay(Capsule().stroke(Theme.composerBorder, lineWidth: Theme.hairline))
                        .opacity(appeared ? 1 : 0)
                }
            }
            Spacer()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(Self.suggestions.enumerated()), id: \.element) { index, item in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onSuggestion(item.prompt)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: item.icon)
                                    .foregroundStyle(Theme.textTertiary)
                                Text(item.title)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            .font(.footnote.weight(.medium))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .overlay(Capsule().stroke(Theme.composerBorder, lineWidth: Theme.hairline))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.pressable)
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared ? 0 : 8)
                        .animation(Theme.spring.delay(0.25 + Double(index) * 0.05), value: appeared)
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 8)
        }
        .onAppear {
            withAnimation(Theme.spring.delay(0.05)) { appeared = true }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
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
                .navigationTitle("แก้ไขข้อความ")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("ยกเลิก") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("ส่ง") { onSubmit() }
                            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }
}

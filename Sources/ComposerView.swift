import SwiftUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers

struct ComposerView: View {
    @EnvironmentObject private var store: ChatStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.chatTheme) private var chatTheme

    @Binding var text: String
    @Binding var images: [ImageAttachment]
    @Binding var files: [FileAttachment]
    @Binding var skill: Skill?
    var onSend: () -> Void
    var onVoiceMode: () -> Void = {}

    @StateObject private var speech = SpeechRecognizer()
    @State private var textBeforeDictation = ""
    @State private var voiceMode = false
    @State private var showSkillPicker = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var showCamera = false
    @State private var showFileImporter = false
    @State private var showModelPicker = false
    @State private var showAttachMenu = false
    @State private var showConnectors = false
    @State private var attachPage: AttachPage = .main

    enum AttachPage { case main, more }
    @State private var alertMessage: String?
    @FocusState private var focused: Bool
    @ObservedObject private var appActions = AppActions.shared

    private var hasContent: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty || !files.isEmpty
    }

    private var canSend: Bool {
        !store.isStreaming && hasContent
    }

    private var expanded: Bool {
        focused || hasContent || speech.isRecording || skill != nil || settings.deepResearch
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let current = skill {
                SkillChip(skill: current) {
                    withAnimation(Theme.spring) { skill = nil }
                }
                .padding(.horizontal, 6)
                .padding(.top, 4)
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
            if !images.isEmpty || !files.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(images) { att in
                            pendingThumb(att)
                        }
                        ForEach(files) { file in
                            pendingFile(file)
                        }
                    }
                    .padding(.top, 6)
                    .padding(.trailing, 6)
                }
                .padding(.horizontal, 4)
            }

            if speech.isRecording {
                HStack(spacing: 8) {
                    Circle().fill(chatTheme.accent).frame(width: 6, height: 6)
                    Text(voiceMode ? tr("กำลังฟัง… พูดจบแล้วกดส่ง") : tr("กำลังฟัง…"))
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.horizontal, 8)
                .transition(.opacity)
            }

            HStack(spacing: 10) {
                if !expanded {
                    attachMenu
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }

                TextField(placeholder, text: $text, axis: .vertical)
                    .font(.body)
                    .tint(chatTheme.accent)
                    .lineLimit(1...8)
                    .focused($focused)
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, expanded ? 8 : 0)
                    .padding(.top, expanded ? 6 : 0)

                if !expanded {
                    micButton
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                    primaryButton
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }

            if expanded {
                HStack(spacing: 8) {
                    attachMenu
                    modelPill
                    if settings.deepResearch {
                        Button {
                            withAnimation(Theme.spring) { settings.deepResearch = false }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "binoculars.fill")
                                    .font(.system(size: 12, weight: .semibold))
                                Text("Research")
                                    .font(.footnote.weight(.semibold))
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .foregroundStyle(chatTheme.accent)
                            .padding(.horizontal, 11)
                            .frame(height: 36)
                            .background(Capsule().fill(chatTheme.accent.opacity(0.14)))
                        }
                        .buttonStyle(.pressable)
                    }
                    if settings.webSearch {
                        Button {
                            settings.webSearch = false
                        } label: {
                            Image(systemName: "globe")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(chatTheme.accent)
                                .frame(width: 36, height: 36)
                                .background(Circle().fill(chatTheme.accent.opacity(0.14)))
                        }
                        .buttonStyle(.pressable)
                    }
                    Spacer(minLength: 4)
                    micButton
                    primaryButton
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Theme.composer)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(Theme.composerBorder, lineWidth: Theme.hairline)
        )
        .shadow(color: .black.opacity(0.05), radius: 14, y: 4)
        .background {
            if showAttachMenu {
                // Tap anywhere else to close.
                Color.black.opacity(0.001)
                    .frame(width: 3000, height: 3000)
                    .contentShape(Rectangle())
                    .onTapGesture { closeAttachMenu() }
            }
        }
        .overlay(alignment: .top) {
            // Zero-height anchor on the composer's top edge; the card hangs UPWARD from it.
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 0)
                .overlay(alignment: .bottomLeading) {
                    if showAttachMenu {
                        attachCard
                            .fixedSize()
                            .padding(.bottom, 10)
                            .padding(.leading, -4)
                    }
                }
        }
        .zIndex(showAttachMenu ? 10 : 0)
        .animation(Theme.spring, value: expanded)
        .animation(Theme.spring, value: speech.isRecording)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .padding(.top, 4)
        .onChange(of: speech.isRecording) {
            // Voice mode: when listening stops, send what was heard.
            if !speech.isRecording && voiceMode {
                voiceMode = false
                if hasContent && !store.isStreaming { onSend() }
            }
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $pickerItems, maxSelectionCount: 5, matching: .images)
        .onChange(of: pickerItems) {
            let items = pickerItems
            guard !items.isEmpty else { return }
            pickerItems = []
            Task {
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let att = ImageStore.save(imageData: data) {
                        await MainActor.run { images.append(att) }
                    }
                }
            }
        }
        .fileImporter(isPresented: $showFileImporter,
                      allowedContentTypes: [.pdf, .plainText, .text, .sourceCode, .json, .commaSeparatedText, .xml, .html],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                var problems: [String] = []
                for url in urls.prefix(5) {
                    do {
                        files.append(try FileStore.importFile(at: url))
                    } catch {
                        problems.append(error.localizedDescription)
                    }
                }
                if !problems.isEmpty { alertMessage = problems.joined(separator: "\n") }
            case .failure(let error):
                alertMessage = error.localizedDescription
            }
        }
        .onChange(of: speech.transcript) {
            guard speech.isRecording else { return }
            let spacer = textBeforeDictation.isEmpty || textBeforeDictation.hasSuffix(" ") ? "" : " "
            text = textBeforeDictation + spacer + speech.transcript
        }
        .onChange(of: speech.errorMessage) {
            if let message = speech.errorMessage { alertMessage = message }
        }
        .alert(tr("แจ้งเตือน"), isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button(tr("ตกลง"), role: .cancel) { alertMessage = nil }
        } message: {
            Text(alertMessage ?? "")
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { image in
                if let data = image.jpegData(compressionQuality: 0.9),
                   let att = ImageStore.save(imageData: data) {
                    images.append(att)
                }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showSkillPicker) {
            SkillPickerSheet { picked in
                withAnimation(Theme.spring) { skill = picked }
            }
            .environmentObject(store)
            .preferredColorScheme(settings.appearance.colorScheme)
        }
        .onChange(of: appActions.focusComposer) { focused = true }
        .sheet(isPresented: $showConnectors) {
            NavigationStack {
                ConnectorsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(tr("เสร็จ")) { showConnectors = false }
                        }
                    }
            }
            .environmentObject(settings)
            .preferredColorScheme(settings.appearance.colorScheme)
        }
        .sheet(isPresented: $showModelPicker) {
            ModelPickerView()
                .environmentObject(settings)
                .preferredColorScheme(settings.appearance.colorScheme)
        }
    }

    private var placeholder: String {
        store.isIncognitoActive ? tr("ถามแบบไม่ระบุตัวตน") : tr("ถาม Clay")
    }

    private var attachMenu: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            focused = false
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                attachPage = .main
                showAttachMenu.toggle()
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(Theme.textPrimary)
                .rotationEffect(.degrees(showAttachMenu ? 45 : 0))
                .frame(width: 40, height: 40)
                .background(Circle().fill(Theme.userBubble))
        }
        .buttonStyle(.pressable)
    }

    private func closeAttachMenu(then action: (() -> Void)? = nil) {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) { showAttachMenu = false }
        if let action {
            // Let the card animate away before a sheet or picker appears.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: action)
        }
    }

    /// The floating card above the composer (Claude-style): big icons, plain labels.
    private var attachCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch attachPage {
            case .main:
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    menuRow("camera", tr("กล้อง")) { closeAttachMenu { showCamera = true } }
                }
                menuRow("photo", tr("รูปภาพ")) { closeAttachMenu { showPhotoPicker = true } }
                menuRow("doc", tr("ไฟล์")) { closeAttachMenu { showFileImporter = true } }
                menuDivider
                menuRow("square.grid.2x2", "Connectors") { closeAttachMenu { showConnectors = true } }
                menuRow("doc.text", "Skills") { closeAttachMenu { showSkillPicker = true } }
                menuRow("ellipsis", tr("เพิ่มเติม")) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { attachPage = .more }
                }
            case .more:
                menuRow("chevron.left", tr("กลับ"), secondary: true) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { attachPage = .main }
                }
                menuDivider
                menuRow("binoculars", "Deep Research", checked: settings.deepResearch) {
                    settings.deepResearch.toggle()
                    if settings.deepResearch { closeAttachMenu { focused = true } }
                }
                menuRow("globe", tr("ค้นหาเว็บ"), checked: settings.webSearch) {
                    settings.webSearch.toggle()
                }
                if ImageGenerator.isEnabled {
                    menuRow("photo.on.rectangle.angled", tr("สร้างรูปภาพ")) {
                        closeAttachMenu {
                            if !text.lowercased().hasPrefix(tr("วาดรูป")) { text = tr("วาดรูป") + " " + text }
                            focused = true
                        }
                    }
                }
                menuDivider
                Text(tr("สไตล์การตอบ"))
                    .font(.footnote)
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .padding(.bottom, 2)
                ForEach(ResponseStyle.allCases) { style in
                    menuRow(style.icon, style.label, checked: settings.style == style, compact: true) {
                        settings.style = style
                    }
                }
            }
        }
        .padding(.vertical, 10)
        .frame(width: 280, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 34, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous).fill(Theme.composer.opacity(0.72)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 34, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 0.6)
        )
        .shadow(color: .black.opacity(0.35), radius: 30, y: 12)
        .transition(.scale(scale: 0.6, anchor: .bottomLeading).combined(with: .opacity))
    }

    private var menuDivider: some View {
        Rectangle()
            .fill(Theme.textPrimary.opacity(0.1))
            .frame(height: 0.5)
            .padding(.horizontal, 24)
            .padding(.vertical, 6)
    }

    private func menuRow(_ icon: String, _ title: String, checked: Bool? = nil, secondary: Bool = false, compact: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            action()
        } label: {
            HStack(spacing: 18) {
                Image(systemName: icon)
                    .font(.system(size: compact ? 18 : 22, weight: .light))
                    .frame(width: 30)
                Text(title)
                    .font(.system(size: compact ? 17 : 20))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if checked == true {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(chatTheme.accent)
                }
            }
            .foregroundStyle(secondary ? Theme.textSecondary : Theme.textPrimary)
            .padding(.horizontal, 24)
            .padding(.vertical, compact ? 9 : 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuRowStyle())
    }

    private var modelPill: some View {
        Button {
            showModelPicker = true
        } label: {
            HStack(spacing: 6) {
                Text(settings.currentModel.name)
                    .foregroundStyle(Theme.textPrimary)
                if settings.style != .normal {
                    Text(settings.style.label)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .font(.subheadline)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(Capsule().fill(Theme.userBubble))
        }
        .buttonStyle(.pressable)
    }

    private var micButton: some View {
        Button {
            toggleDictation()
        } label: {
            Image(systemName: speech.isRecording && !voiceMode ? "waveform" : "mic")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(speech.isRecording && !voiceMode ? .white : Theme.textPrimary)
                .symbolEffect(.variableColor.iterative, isActive: speech.isRecording && !voiceMode)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 40, height: 40)
                .background(Circle().fill(speech.isRecording && !voiceMode ? chatTheme.accent : Theme.userBubble))
        }
        .buttonStyle(.pressable)
        .disabled(store.isStreaming || voiceMode)
    }

    /// White circle on the right: stop / send / voice.
    private var primaryButton: some View {
        let icon: String
        if store.isStreaming {
            icon = "stop.fill"
        } else if voiceMode || hasContent {
            icon = "arrow.up"
        } else {
            icon = "waveform"
        }
        return Button {
            if store.isStreaming {
                store.stop()
            } else if voiceMode {
                speech.stop()
            } else if hasContent {
                if speech.isRecording { speech.stop() }
                onSend()
            } else {
                onVoiceMode()
            }
        } label: {
            Image(systemName: icon)
                .font(.system(size: icon == "stop.fill" ? 13 : 17, weight: .semibold))
                .foregroundStyle(icon == "arrow.up" && chatTheme != .clay ? Color.white : Color.black)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 40, height: 40)
                .background(Circle().fill(icon == "arrow.up" && chatTheme != .clay ? chatTheme.accent : Color(UIColor(hex: 0xF2F1ED))))
        }
        .buttonStyle(.pressable)
        .animation(Theme.spring, value: icon)
    }

    private func startVoice() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        textBeforeDictation = text
        voiceMode = true
        focused = false
        speech.start(localeIdentifier: SpeechLanguage.current.rawValue)
    }

    private func toggleDictation() {
        if speech.isRecording {
            speech.stop()
        } else {
            textBeforeDictation = text
            focused = false
            speech.start(localeIdentifier: SpeechLanguage.current.rawValue)
        }
    }

    private func pendingThumb(_ att: ImageAttachment) -> some View {
        ZStack(alignment: .topTrailing) {
            if let ui = ImageStore.image(for: att) {
                Image(uiImage: ui)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            removeButton {
                images.removeAll { $0.id == att.id }
                ImageStore.delete(att)
            }
        }
    }

    private func pendingFile(_ file: FileAttachment) -> some View {
        ZStack(alignment: .topTrailing) {
            FileChip(file: file)
                .frame(height: 64)
            removeButton {
                files.removeAll { $0.id == file.id }
                FileStore.delete(file)
            }
        }
    }

    private func removeButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 18))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .black.opacity(0.6))
        }
        .offset(x: 6, y: -6)
    }
}

// MARK: - Camera

struct CameraPicker: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                parent.onImage(image)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

// MARK: - Model picker

struct ModelPickerView: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    modelRow(id: ModelOption.autoID, name: "✨ Auto", subtitle: ModelOption.auto.subtitle)
                } footer: {
                    Text(tr("รูป/PDF/ค้นเว็บ → Gemini · โค้ดและคณิต → Groq · ถ้าเจ้าไหนล่มจะสลับให้เอง"))
                }

                ForEach([Provider.gemini, Provider.groq, Provider.anthropic]) { provider in
                    Section(provider.displayName) {
                        ForEach(ModelOption.presets.filter { $0.provider == provider && !$0.isAuto }) { option in
                            let noKey = !option.isLocked && settings.apiKey(for: provider).isEmpty
                            modelRow(id: option.id, name: option.name,
                                     subtitle: noKey ? trf("ใส่ %@ key ในตั้งค่าก่อน", provider.displayName) : option.subtitle,
                                     locked: option.isLocked)
                        }
                    }
                }

                let custom = settings.customModelID.trimmingCharacters(in: .whitespaces)
                if !custom.isEmpty && !ModelOption.isProviderLocked(settings.customProvider) {
                    Section(tr("กำหนดเอง")) {
                        modelRow(id: "custom", name: custom, subtitle: settings.customProvider.displayName)
                    }
                }

                Section {
                    Toggle(tr("แสดงความคิด (Thinking)"), isOn: $settings.showThinking)
                } footer: {
                    Text(tr("ให้ AI แสดงขั้นตอนการคิดก่อนตอบ (รองรับเฉพาะบางรุ่น)"))
                }
            }
            .navigationTitle(tr("เลือกโมเดล"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("เสร็จ")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func modelRow(id: String, name: String, subtitle: String, locked: Bool = false) -> some View {
        Button {
            guard !locked else { return }
            settings.modelID = id
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).foregroundStyle(locked ? Theme.textSecondary : Theme.textPrimary)
                    Text(locked ? tr("ล็อกอยู่ · ยังใช้ไม่ได้") : subtitle)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if locked {
                    Image(systemName: "lock.fill").foregroundStyle(Theme.textSecondary)
                } else if settings.modelID == id || (settings.modelID != "custom" && settings.currentModel.id == id) {
                    Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(locked)
        .opacity(locked ? 0.6 : 1)
    }
}

// MARK: - Copied link / text

/// When you copy something in another app and come back, offers to bring it into the chat.
/// Uses PasteButton, so iOS doesn't show the "Allow paste" prompt.
struct ClipboardChip: View {
    @Binding var input: String
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("clipboardSeenCount") private var seenCount = -1
    @State private var visible = false
    @State private var isLink = false

    var body: some View {
        Group {
            if visible {
                HStack(spacing: 10) {
                    Image(systemName: isLink ? "link" : "doc.on.clipboard")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.accent)
                    Text(isLink ? tr("มีลิงก์ที่คัดลอกไว้") : tr("มีข้อความที่คัดลอกไว้"))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer(minLength: 4)
                    PasteButton(payloadType: String.self) { strings in
                        guard let text = strings.first?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
                        DispatchQueue.main.async {
                            let looksLikeLink = text.hasPrefix("http") && !text.contains(" ")
                            let prefix = looksLikeLink ? tr("สรุปลิงก์นี้ให้หน่อย: ") : ""
                            input = input.isEmpty ? prefix + text : input + "\n" + text
                            dismiss()
                        }
                    }
                    .buttonBorderShape(.capsule)
                    .labelStyle(.titleOnly)
                    .tint(Theme.accent)
                    .controlSize(.small)
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.leading, 14)
                .padding(.trailing, 8)
                .padding(.vertical, 6)
                .background(Capsule().fill(Theme.composer))
                .overlay(Capsule().stroke(Theme.composerBorder, lineWidth: 0.5))
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Theme.spring, value: visible)
        .onAppear(perform: check)
        .onChange(of: scenePhase) {
            if scenePhase == .active { check() }
        }
    }

    private func check() {
        let board = UIPasteboard.general
        // hasURLs / hasStrings don't read the contents, so no paste prompt.
        guard board.changeCount != seenCount, board.hasURLs || board.hasStrings else { return }
        isLink = board.hasURLs
        visible = true
    }

    private func dismiss() {
        seenCount = UIPasteboard.general.changeCount
        visible = false
    }
}

/// Row highlight while pressed, like a system menu.
private struct MenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Theme.textPrimary.opacity(configuration.isPressed ? 0.08 : 0))
    }
}

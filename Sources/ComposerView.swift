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
    var onSend: () -> Void

    @StateObject private var speech = SpeechRecognizer()
    @State private var textBeforeDictation = ""
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var showCamera = false
    @State private var showFileImporter = false
    @State private var showModelPicker = false
    @State private var alertMessage: String?
    @FocusState private var focused: Bool

    private var hasContent: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty || !files.isEmpty
    }

    private var canSend: Bool {
        !store.isStreaming && hasContent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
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
            }

            if speech.isRecording {
                HStack(spacing: 8) {
                    Circle().fill(Theme.accent).frame(width: 6, height: 6)
                    Text("กำลังฟัง…")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.horizontal, 4)
            }

            TextField("ถามอะไรก็ได้", text: $text, axis: .vertical)
                .font(.body)
                .tint(chatTheme.accent)
                .lineLimit(1...8)
                .focused($focused)
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 4)

            HStack(spacing: 8) {
                attachMenu

                Button {
                    showModelPicker = true
                } label: {
                    HStack(spacing: 4) {
                        Text(settings.currentModel.name)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 6)
                    .frame(height: 32)
                }
                .buttonStyle(.plain)

                if settings.webSearch {
                    Button {
                        settings.webSearch = false
                    } label: {
                        Image(systemName: "globe")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Theme.accent.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                }

                if settings.style != .normal {
                    Image(systemName: settings.style.icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Theme.accent.opacity(0.14)))
                }

                Spacer()

                ZStack {
                    if store.isStreaming {
                        Button {
                            store.stop()
                        } label: {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Theme.background)
                                .frame(width: 32, height: 32)
                                .background(Circle().fill(Theme.textPrimary))
                        }
                        .buttonStyle(.pressable)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                    } else if hasContent && !speech.isRecording {
                        Button {
                            onSend()
                        } label: {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(Circle().fill(chatTheme.accent))
                        }
                        .buttonStyle(.pressable)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                    } else {
                        Button {
                            toggleDictation()
                        } label: {
                            Image(systemName: speech.isRecording ? "waveform" : "mic")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(speech.isRecording ? .white : Theme.textSecondary)
                                .symbolEffect(.variableColor.iterative, isActive: speech.isRecording)
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: 32, height: 32)
                                .background(Circle().fill(speech.isRecording ? chatTheme.accent : Color.clear))
                        }
                        .buttonStyle(.pressable)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
                .frame(width: 32, height: 32)
                .animation(Theme.spring, value: store.isStreaming)
                .animation(Theme.spring, value: hasContent)
                .animation(Theme.spring, value: speech.isRecording)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .fill(Theme.composer)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .stroke(Theme.composerBorder, lineWidth: Theme.hairline)
        )
        .shadow(color: .black.opacity(0.035), radius: 12, y: 4)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .padding(.top, 4)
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
        .alert("แจ้งเตือน", isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("ตกลง", role: .cancel) { alertMessage = nil }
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
        .sheet(isPresented: $showModelPicker) {
            ModelPickerView()
                .environmentObject(settings)
                .preferredColorScheme(settings.appearance.colorScheme)
        }
    }

    private var attachMenu: some View {
        Menu {
            Section {
                Button {
                    showPhotoPicker = true
                } label: {
                    Label("คลังรูปภาพ", systemImage: "photo.on.rectangle")
                }
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button {
                        showCamera = true
                    } label: {
                        Label("ถ่ายรูป", systemImage: "camera")
                    }
                }
                Button {
                    showFileImporter = true
                } label: {
                    Label("ไฟล์ (PDF, ข้อความ, โค้ด)", systemImage: "doc")
                }
            }
            Section {
                Toggle(isOn: $settings.webSearch) {
                    Label("ค้นหาเว็บ", systemImage: "globe")
                }
                Picker(selection: $settings.style) {
                    ForEach(ResponseStyle.allCases) { style in
                        Label(style.label, systemImage: style.icon).tag(style)
                    }
                } label: {
                    Label("สไตล์การตอบ: \(settings.style.label)", systemImage: "paintbrush")
                }
                .pickerStyle(.menu)
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 32, height: 32)
                .overlay(Circle().stroke(Theme.composerBorder, lineWidth: Theme.hairline))
        }
    }

    private func toggleDictation() {
        if speech.isRecording {
            speech.stop()
        } else {
            textBeforeDictation = text
            focused = false
            speech.start(localeIdentifier: Locale.current.language.languageCode?.identifier == "en" ? "en-US" : "th-TH")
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
                ForEach(Provider.allCases) { provider in
                    Section(provider.displayName) {
                        ForEach(ModelOption.presets.filter { $0.provider == provider }) { option in
                            modelRow(id: option.id, name: option.name, subtitle: option.subtitle, locked: option.isLocked)
                        }
                    }
                }

                let custom = settings.customModelID.trimmingCharacters(in: .whitespaces)
                if !custom.isEmpty && !ModelOption.isProviderLocked(settings.customProvider) {
                    Section("กำหนดเอง") {
                        modelRow(id: "custom", name: custom, subtitle: settings.customProvider.displayName)
                    }
                }

                Section {
                    Toggle("แสดงความคิด (Thinking)", isOn: $settings.showThinking)
                } footer: {
                    Text("ให้ AI แสดงขั้นตอนการคิดก่อนตอบ (รองรับเฉพาะบางรุ่น)")
                }
            }
            .navigationTitle("เลือกโมเดล")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("เสร็จ") { dismiss() }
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
                    Text(locked ? "ล็อกอยู่ · ยังใช้ไม่ได้" : subtitle)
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

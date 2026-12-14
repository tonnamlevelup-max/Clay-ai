import SwiftUI
import UIKit

// MARK: - Main settings screen

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var store: ChatStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDeleteAll = false
    @State private var showAbout = false

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    private var keyStatus: String {
        let hasGemini = !settings.geminiKey.isEmpty || !settings.groqKey.isEmpty
        let hasClaude = !ModelOption.claudeLocked && !settings.anthropicKey.isEmpty
        return (hasGemini || hasClaude) ? "เชื่อมต่อแล้ว" : "ยังไม่ได้ใส่"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    profileCard

                    SettingsCard {
                        SettingsRow(icon: "key", title: "API key", value: keyStatus) {
                            APIKeySettings()
                        }
                        SettingsRow(icon: "cpu", title: "โมเดลและคำสั่ง", value: settings.currentModel.name) {
                            ModelSettings()
                        }
                        SettingsRow(icon: "brain.head.profile", title: "ความจำ",
                                    value: settings.memoryEnabled ? "\(store.memories.count)" : "ปิด", isLast: true) {
                            MemoryListView()
                                .scrollContentBackground(.hidden)
                                .background(Theme.background)
                        }
                    }

                    SettingsCard {
                        SettingsRow(icon: "paintpalette", title: "หน้าตา", value: settings.appearance.label) {
                            AppearanceSettings()
                        }
                        SettingsRow(icon: "person.crop.circle", title: "Clay ของคุณ") {
                            PersonalSettings()
                        }
                        SettingsRow(icon: "square.grid.2x2", title: "ความสามารถ") {
                            CapabilitiesSettings()
                        }
                        SettingsRow(icon: "puzzlepiece.extension", title: "Skills", value: "\(store.skills.filter { $0.isEnabled }.count)") {
                            SkillsSettings()
                        }
                        SettingsRow(icon: "lock.shield", title: "ความเป็นส่วนตัว", isLast: true) {
                            PrivacySettings()
                        }
                    }

                    SettingsCard {
                        SettingsRow(icon: "iphone", title: "แอป", value: "v\(appVersion)", isLast: true) {
                            AppInfoSettings(closeSettings: { dismiss() })
                        }
                    }

                    SettingsCard {
                        Button {
                            confirmDeleteAll = true
                        } label: {
                            HStack(spacing: 16) {
                                Image(systemName: "trash")
                                    .font(.system(size: 18))
                                    .frame(width: 28)
                                Text("ลบแชตทั้งหมด")
                                    .font(.body)
                                Spacer()
                            }
                            .foregroundStyle(Color(UIColor.systemRed).opacity(0.85))
                            .padding(.horizontal, 18)
                            .frame(minHeight: 56)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.pressable)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("ตั้งค่า")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    CircleButton(icon: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    CircleButton(icon: "info") { showAbout = true }
                }
            }
            .confirmationDialog("ลบแชตทั้งหมด?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                Button("ลบทั้งหมด", role: .destructive) { store.deleteAll() }
                Button("ยกเลิก", role: .cancel) {}
            } message: {
                Text("มี \(store.conversations.count) แชต ลบแล้วกู้คืนไม่ได้")
            }
            .alert("Clay", isPresented: $showAbout) {
                Button("ตกลง", role: .cancel) {}
            } message: {
                Text("เวอร์ชัน \(appVersion)\nสร้างโดย Claycover'Teams\n\nผู้ช่วย AI ส่วนตัวของคุณ\nแชตและ key เก็บอยู่ในเครื่องนี้เท่านั้น")
            }
        }
        .tint(Theme.accent)
    }

    private var profileCard: some View {
        NavigationLink {
            AccountSettings()
        } label: {
            HStack(spacing: 16) {
                ZStack {
                    Circle().fill(Theme.userBubble)
                    Text(initial)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                }
                .frame(width: 56, height: 56)

                VStack(alignment: .leading, spacing: 3) {
                    Text(settings.userName.isEmpty ? "ตั้งชื่อของคุณ" : settings.userName)
                        .font(.title3.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("ส่วนตัว · \(settings.currentModel.name)")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .background(Theme.composer, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
    }

    private var initial: String {
        let name = settings.userName.trimmingCharacters(in: .whitespaces)
        return name.first.map { String($0).uppercased() } ?? "C"
    }
}

// MARK: - Building blocks

struct CircleButton: View {
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 36, height: 36)
                .background(Theme.composer, in: Circle())
        }
        .buttonStyle(.pressable)
    }
}

/// Rounded group of rows, like iOS / Claude settings.
struct SettingsCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .background(Theme.composer, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

struct SettingsRow<Destination: View>: View {
    let icon: String
    let title: String
    var value: String? = nil
    var isLast: Bool = false
    let destination: Destination

    init(icon: String, title: String, value: String? = nil, isLast: Bool = false,
         @ViewBuilder destination: () -> Destination) {
        self.icon = icon
        self.title = title
        self.value = value
        self.isLast = isLast
        self.destination = destination()
    }

    var body: some View {
        NavigationLink {
            destination
        } label: {
            HStack(spacing: 16) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 28)
                Text(title)
                    .font(.body)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 8)
                if let value = value {
                    Text(value)
                        .font(.body)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(.horizontal, 18)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            if !isLast {
                Rectangle()
                    .fill(Theme.divider)
                    .frame(height: Theme.hairline)
                    .padding(.leading, 62)
            }
        }
    }
}

/// Standard look for every settings sub-page.
struct SettingsPage<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        Form {
            content
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Sub-pages

struct AccountSettings: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        SettingsPage(title: "บัญชี") {
            Section {
                TextField("ชื่อของคุณ", text: $settings.userName)
            } header: {
                Text("ชื่อ")
            } footer: {
                Text("ใช้ทักทายในหน้าแชตใหม่ และให้ AI รู้จักคุณ")
            }
        }
    }
}

struct APIKeySettings: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        SettingsPage(title: "API key") {
            Section {
                SecureField("AIza…", text: $settings.geminiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Link("รับ key ฟรีที่ aistudio.google.com", destination: URL(string: "https://aistudio.google.com/apikey")!)
                    .font(.footnote)
            } header: {
                Text("Gemini")
            } footer: {
                Text("key ถูกเก็บใน Keychain ของเครื่องนี้เท่านั้น")
            }

            Section {
                SecureField("gsk_…", text: $settings.groqKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Link("รับ key ฟรีที่ console.groq.com", destination: URL(string: "https://console.groq.com/keys")!)
                    .font(.footnote)
            } header: {
                Text("Groq")
            } footer: {
                Text("ฟรี ไม่ต้องผูกบัตร ตอบเร็วมาก เก่งโค้ดและคณิต (อ่านรูปและ PDF ไม่ได้) ใส่ทั้ง Gemini และ Groq เพื่อให้โหมด Auto ทำงานได้เต็มที่")
            }

            if !ModelOption.claudeLocked {
                Section {
                    SecureField("sk-ant-…", text: $settings.anthropicKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Link("รับ key ที่ console.anthropic.com", destination: URL(string: "https://console.anthropic.com/settings/keys")!)
                        .font(.footnote)
                } header: {
                    Text("Claude")
                } footer: {
                    Text("ต้องเติมเครดิตในบัญชี API ก่อนใช้งาน (คนละส่วนกับแพ็กเกจ Claude Pro)")
                }
            }
        }
    }
}

struct ModelSettings: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        SettingsPage(title: "โมเดลและคำสั่ง") {
            Section {
                ForEach(ModelOption.presets.filter { !$0.isLocked }) { option in
                    Button {
                        settings.modelID = option.id
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.name).foregroundStyle(Theme.textPrimary)
                                Text(option.subtitle).font(.caption).foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            if settings.currentModel.id == option.id && settings.modelID != "custom" {
                                Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("โมเดลเริ่มต้น")
            }

            Section {
                TextEditor(text: $settings.systemPrompt)
                    .frame(minHeight: 120)
                    .font(.callout)
            } header: {
                Text("คำสั่งระบบ (System prompt)")
            } footer: {
                Text("กำหนดบุคลิกและวิธีตอบของ AI ในทุกแชต")
            }

            Section {
                Stepper(value: $settings.maxTokens, in: 1000...64000, step: 1000) {
                    HStack {
                        Text("ความยาวคำตอบสูงสุด")
                        Spacer()
                        Text("\(settings.maxTokens)")
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            } footer: {
                Text("หน่วยเป็น token ยิ่งมากยิ่งตอบได้ยาว")
            }

            GroqModelsSection()

            Section {
                Picker("ผู้ให้บริการ", selection: $settings.customProvider) {
                    ForEach(Provider.allCases.filter { !ModelOption.isProviderLocked($0) }) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                TextField("model id เช่น gemini-4-hydrogen", text: $settings.customModelID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    settings.modelID = "custom"
                } label: {
                    HStack {
                        Text("ใช้โมเดลนี้")
                        Spacer()
                        if settings.modelID == "custom" {
                            Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                        }
                    }
                }
                .disabled(settings.customModelID.trimmingCharacters(in: .whitespaces).isEmpty)
            } header: {
                Text("โมเดลกำหนดเอง")
            } footer: {
                Text("ใช้เมื่อมีโมเดลรุ่นใหม่ที่ยังไม่อยู่ในรายการ ตอนนี้ใช้: \(settings.currentModel.id)")
            }
        }
    }
}

struct AppearanceSettings: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        SettingsPage(title: "หน้าตา") {
            Section {
                Picker("ธีม", selection: $settings.appearance) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } header: {
                Text("โหมดสี")
            }

            Section {
                Toggle("การสั่นตอบสนอง", isOn: $settings.haptics)
            } footer: {
                Text("ธีมของแต่ละแชต (เช่น Love) เปลี่ยนได้ที่ แตะชื่อแชต → ธีมแชต")
            }
        }
    }
}

struct PersonalSettings: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        SettingsPage(title: "Clay ของคุณ") {
            Section {
                TextEditor(text: $settings.aboutUser)
                    .frame(minHeight: 120)
                    .font(.callout)
            } header: {
                Text("ข้อมูลเกี่ยวกับคุณ")
            } footer: {
                Text("เช่น อาชีพ ความสนใจ หรือวิธีที่อยากให้ตอบ AI จะนำไปใช้ทุกแชต")
            }

            Section {
                Picker("สไตล์การตอบ", selection: $settings.style) {
                    ForEach(ResponseStyle.allCases) { style in
                        Label(style.label, systemImage: style.icon).tag(style)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("สไตล์การตอบ")
            }
        }
    }
}

struct CapabilitiesSettings: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        SettingsPage(title: "ความสามารถ") {
            Section {
                Toggle(isOn: $settings.webSearch) {
                    SettingLabel(title: "ค้นหาเว็บ", detail: "ให้ AI ค้นข้อมูลล่าสุดจากอินเทอร์เน็ต", icon: "globe")
                }
                Toggle(isOn: $settings.artifactsEnabled) {
                    SettingLabel(title: "Artifacts", detail: "สร้างหน้าเว็บ แอป แผนภาพ และเอกสารแยกเป็นการ์ด", icon: "square.stack.3d.up")
                }
                Toggle(isOn: $settings.inlineVisualsEnabled) {
                    SettingLabel(title: "กราฟและแผนภาพในคำตอบ", detail: "ให้ AI วาดกราฟ แผนภาพ และภาพประกอบแทรกในคำตอบทันที", icon: "chart.xyaxis.line")
                }
                Toggle(isOn: $settings.fileCreationEnabled) {
                    SettingLabel(title: "สร้างไฟล์", detail: "ให้ AI สร้างไฟล์ให้ดาวน์โหลด เช่น CSV (เปิดใน Excel), Markdown, โค้ด", icon: "doc.badge.plus")
                }
                Toggle(isOn: $settings.showThinking) {
                    SettingLabel(title: "แสดงความคิด", detail: "ดูขั้นตอนการคิดของ AI ก่อนตอบ", icon: "sparkles")
                }
                Toggle(isOn: $settings.memoryEnabled) {
                    SettingLabel(title: "ความจำ", detail: "ให้ AI จำเรื่องสำคัญจากแชตก่อนๆ", icon: "brain.head.profile")
                }
            }
        }
    }
}

struct SettingLabel: View {
    let title: String
    let detail: String
    let icon: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Theme.textPrimary)
                Text(detail).font(.caption).foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct PrivacySettings: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var store: ChatStore

    var body: some View {
        SettingsPage(title: "ความเป็นส่วนตัว") {
            Section {
                Toggle(isOn: Binding(
                    get: { settings.appLockEnabled },
                    set: { newValue in
                        let reason = newValue ? "ยืนยันเพื่อเปิดการล็อกแอป" : "ยืนยันเพื่อปิดการล็อกแอป"
                        Biometrics.authenticate(reason: reason) { ok in
                            if ok { settings.appLockEnabled = newValue }
                        }
                    }
                )) {
                    SettingLabel(title: "ล็อกด้วย \(Biometrics.label)",
                                 detail: "ต้องยืนยันตัวตนทุกครั้งที่เปิดแอป",
                                 icon: Biometrics.icon)
                }
                .disabled(!Biometrics.available)
            }

            Section {
                HStack {
                    Text("แชตทั้งหมด")
                    Spacer()
                    Text("\(store.conversations.count)").foregroundStyle(Theme.textSecondary)
                }
                HStack {
                    Text("โปรเจกต์")
                    Spacer()
                    Text("\(store.projects.count)").foregroundStyle(Theme.textSecondary)
                }
                HStack {
                    Text("ความจำ")
                    Spacer()
                    Text("\(store.memories.count)").foregroundStyle(Theme.textSecondary)
                }
            } header: {
                Text("ข้อมูลในเครื่องนี้")
            } footer: {
                Text("แชต ไฟล์ และความจำทั้งหมดเก็บอยู่ในเครื่องนี้เท่านั้น ข้อความจะถูกส่งไปยังผู้ให้บริการ AI ที่คุณเลือกเฉพาะตอนที่ถามเท่านั้น")
            }
        }
    }
}

struct AppInfoSettings: View {
    @EnvironmentObject private var settings: AppSettings
    var closeSettings: () -> Void

    var body: some View {
        SettingsPage(title: "แอป") {
            Section {
                HStack(spacing: 14) {
                    MaliLogo(size: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Clay").font(.headline)
                        Text("โดย Claycover'Teams")
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                        Text("เวอร์ชัน \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")")
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(.vertical, 6)
            }

            Section {
                Button("แสดงหน้าต้อนรับอีกครั้ง") {
                    closeSettings()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        settings.hasOnboarded = false
                    }
                }
            }
        }
    }
}


/// Lists every chat model on the user's Groq account so new ones can be picked without an app update.
struct GroqModelsSection: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var models: [String] = []
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        Section {
            Button {
                load()
            } label: {
                HStack {
                    Text(models.isEmpty ? "ดึงรายชื่อโมเดลจาก Groq" : "รีเฟรชรายชื่อ")
                    Spacer()
                    if loading { ProgressView() }
                }
            }
            .disabled(settings.groqKey.isEmpty || loading)

            ForEach(models, id: \.self) { id in
                Button {
                    settings.customProvider = .groq
                    settings.customModelID = id
                    settings.modelID = "custom"
                } label: {
                    HStack {
                        Text(id)
                            .font(.callout.monospaced())
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        if settings.modelID == "custom" && settings.customModelID == id {
                            Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                        }
                    }
                }
            }
        } header: {
            Text("โมเดลทั้งหมดบน Groq")
        } footer: {
            Text(error ?? (settings.groqKey.isEmpty ? "ใส่ Groq key ก่อนนะครับ" : "แตะชื่อโมเดลเพื่อใช้ (ไม่ใช่โหมด Auto)"))
        }
    }

    private func load() {
        loading = true
        error = nil
        let key = settings.groqKey.trimmingCharacters(in: .whitespacesAndNewlines)
        Task { @MainActor in
            do {
                models = try await AIService.listGroqModels(key: key)
                if models.isEmpty { error = "ไม่พบโมเดล" }
            } catch {
                self.error = error.localizedDescription
            }
            loading = false
        }
    }
}

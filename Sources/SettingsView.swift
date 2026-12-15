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
        return (hasGemini || hasClaude) ? tr("เชื่อมต่อแล้ว") : tr("ยังไม่ได้ใส่")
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
                        SettingsRow(icon: "cpu", title: tr("โมเดลและคำสั่ง"), value: settings.currentModel.name) {
                            ModelSettings()
                        }
                        SettingsRow(icon: "brain.head.profile", title: tr("ความจำ"),
                                    value: settings.memoryEnabled ? "\(store.memories.count)" : tr("ปิด"), isLast: true) {
                            MemoryListView()
                                .scrollContentBackground(.hidden)
                                .background(Theme.background)
                        }
                    }

                    SettingsCard {
                        SettingsRow(icon: "paintpalette", title: tr("หน้าตา"), value: settings.language.label) {
                            AppearanceSettings()
                        }
                        SettingsRow(icon: "person.crop.circle", title: tr("Clay ของคุณ")) {
                            PersonalSettings()
                        }
                        SettingsRow(icon: "square.grid.2x2", title: tr("ความสามารถ")) {
                            CapabilitiesSettings()
                        }
                        SettingsRow(icon: "puzzlepiece.extension", title: "Skills", value: "\(store.skills.filter { $0.isEnabled }.count)") {
                            SkillsSettings()
                        }
                        SettingsRow(icon: "lock.shield", title: tr("ความเป็นส่วนตัว"), isLast: true) {
                            PrivacySettings()
                        }
                    }

                    SettingsCard {
                        SettingsRow(icon: "iphone", title: tr("แอป"), value: "v\(appVersion)", isLast: true) {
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
                                Text(tr("ลบแชตทั้งหมด"))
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
            .navigationTitle(tr("ตั้งค่า"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    CircleButton(icon: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    CircleButton(icon: "info") { showAbout = true }
                }
            }
            .confirmationDialog(tr("ลบแชตทั้งหมด?"), isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                Button(tr("ลบทั้งหมด"), role: .destructive) { store.deleteAll() }
                Button(tr("ยกเลิก"), role: .cancel) {}
            } message: {
                Text(trf("มี %@ แชต ลบแล้วกู้คืนไม่ได้", store.conversations.count))
            }
            .alert("Clay", isPresented: $showAbout) {
                Button(tr("ตกลง"), role: .cancel) {}
            } message: {
                Text(trf("เวอร์ชัน %@\nสร้างโดย Claycover'Teams\n\nผู้ช่วย AI ส่วนตัวของคุณ\nแชตและ key เก็บอยู่ในเครื่องนี้เท่านั้น", appVersion))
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
                    if let pic = GoogleAccount.shared.profile?.picture, GoogleAccount.shared.isSignedIn, let url = URL(string: pic) {
                        AsyncImage(url: url) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Color.clear
                        }
                        .clipShape(Circle())
                    }
                }
                .frame(width: 56, height: 56)

                VStack(alignment: .leading, spacing: 3) {
                    Text(settings.userName.isEmpty ? tr("ตั้งชื่อของคุณ") : settings.userName)
                        .font(.title3.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text(GoogleAccount.shared.isSignedIn ? (GoogleAccount.shared.profile?.email ?? "")
                         : trf("ส่วนตัว · %@", settings.currentModel.name))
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
        SettingsPage(title: tr("บัญชี")) {
            Section {
                TextField(tr("ชื่อของคุณ"), text: $settings.userName)
            } header: {
                Text(tr("ชื่อ"))
            } footer: {
                Text(tr("ใช้ทักทายในหน้าแชตใหม่ และให้ AI รู้จักคุณ"))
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
                Link(tr("รับ key ฟรีที่ aistudio.google.com"), destination: URL(string: "https://aistudio.google.com/apikey")!)
                    .font(.footnote)
            } header: {
                Text("Gemini")
            } footer: {
                Text(tr("key ถูกเก็บใน Keychain ของเครื่องนี้เท่านั้น"))
            }

            Section {
                SecureField("gsk_…", text: $settings.groqKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Link(tr("รับ key ฟรีที่ console.groq.com"), destination: URL(string: "https://console.groq.com/keys")!)
                    .font(.footnote)
            } header: {
                Text("Groq")
            } footer: {
                Text(tr("ฟรี ไม่ต้องผูกบัตร ตอบเร็วมาก เก่งโค้ดและคณิต (อ่านรูปและ PDF ไม่ได้) ใส่ทั้ง Gemini และ Groq เพื่อให้โหมด Auto ทำงานได้เต็มที่"))
            }

            if !ModelOption.claudeLocked {
                Section {
                    SecureField("sk-ant-…", text: $settings.anthropicKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Link(tr("รับ key ที่ console.anthropic.com"), destination: URL(string: "https://console.anthropic.com/settings/keys")!)
                        .font(.footnote)
                } header: {
                    Text("Claude")
                } footer: {
                    Text(tr("ต้องเติมเครดิตในบัญชี API ก่อนใช้งาน (คนละส่วนกับแพ็กเกจ Claude Pro)"))
                }
            }
        }
    }
}

struct ModelSettings: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        SettingsPage(title: tr("โมเดลและคำสั่ง")) {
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
                Text(tr("โมเดลเริ่มต้น"))
            }

            Section {
                TextEditor(text: $settings.systemPrompt)
                    .frame(minHeight: 120)
                    .font(.callout)
            } header: {
                Text(tr("คำสั่งระบบ (System prompt)"))
            } footer: {
                Text(tr("กำหนดบุคลิกและวิธีตอบของ AI ในทุกแชต"))
            }

            Section {
                Stepper(value: $settings.maxTokens, in: 1000...64000, step: 1000) {
                    HStack {
                        Text(tr("ความยาวคำตอบสูงสุด"))
                        Spacer()
                        Text("\(settings.maxTokens)")
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            } footer: {
                Text(tr("หน่วยเป็น token ยิ่งมากยิ่งตอบได้ยาว"))
            }

            GroqModelsSection()

            Section {
                Picker(tr("ผู้ให้บริการ"), selection: $settings.customProvider) {
                    ForEach(Provider.allCases.filter { !ModelOption.isProviderLocked($0) }) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                TextField(tr("model id เช่น gemini-4-hydrogen"), text: $settings.customModelID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    settings.modelID = "custom"
                } label: {
                    HStack {
                        Text(tr("ใช้โมเดลนี้"))
                        Spacer()
                        if settings.modelID == "custom" {
                            Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                        }
                    }
                }
                .disabled(settings.customModelID.trimmingCharacters(in: .whitespaces).isEmpty)
            } header: {
                Text(tr("โมเดลกำหนดเอง"))
            } footer: {
                Text(trf("ใช้เมื่อมีโมเดลรุ่นใหม่ที่ยังไม่อยู่ในรายการ ตอนนี้ใช้: %@", settings.currentModel.id))
            }
        }
    }
}

struct AppearanceSettings: View {
    @EnvironmentObject private var settings: AppSettings
    @AppStorage("voiceBargeIn") private var voiceBargeIn = true
    @AppStorage("fxEnabled") private var fxEnabled = true
    @AppStorage("fxSounds") private var fxSounds = true
    @AppStorage("fxStreamHaptics") private var fxStreamHaptics = true
    @State private var speechLanguage = SpeechLanguage.current

    var body: some View {
        SettingsPage(title: tr("หน้าตา")) {
            Section {
                Picker("Language / ภาษา", selection: $settings.language) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.label).tag(lang)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } header: {
                Text("Language / ภาษา")
            }

            Section {
                Toggle(isOn: $fxEnabled.animation()) {
                    SettingLabel(title: tr("เอฟเฟกต์และแอนิเมชัน"), detail: tr("ข้อความเฟดขึ้น, โลโก้ขยับตอนคิด, รูปค่อยๆ ปรากฏ, ขอบจอเรืองแสงตอนทำงาน, วงกลมเสียงแบบของเหลว"), icon: "sparkles")
                }
                if fxEnabled {
                    Toggle(isOn: $fxSounds) {
                        SettingLabel(title: tr("เสียงเอฟเฟกต์"), detail: tr("เสียงสั้นๆ ตอนส่ง ตอบเสร็จ รูปเสร็จ และงานเสร็จ"), icon: "speaker.wave.2")
                    }
                    Toggle(isOn: $fxStreamHaptics) {
                        SettingLabel(title: tr("สั่นเบาๆ ตอนพิมพ์คำตอบ"), detail: tr("รู้สึกถึงข้อความที่กำลังไหลเข้ามา"), icon: "iphone.radiowaves.left.and.right")
                    }
                    Button {
                        let all: [SoundFX.Sound] = [.send, .reply, .image, .success]
                        Task { @MainActor in
                            for snd in all {
                                SoundFX.shared.play(snd)
                                try? await Task.sleep(nanoseconds: 700_000_000)
                            }
                        }
                    } label: {
                        Label(tr("ลองฟังเสียง"), systemImage: "play.circle")
                    }
                }
            } header: {
                Text(tr("เอฟเฟกต์ (Beta)"))
            } footer: {
                Text(tr("ถ้าเปิด \"ลดการเคลื่อนไหว\" ในการตั้งค่า iPhone เอฟเฟกต์ที่ขยับจะปิดเอง เสียงจะเงียบเมื่อเปิดโหมดปิดเสียง"))
            }

            Section {
                Picker(tr("ภาษาที่พูด"), selection: $speechLanguage) {
                    ForEach(SpeechLanguage.allCases) { lang in
                        Text(lang.label).tag(lang)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                .onChange(of: speechLanguage) { SpeechLanguage.current = speechLanguage }
            } header: {
                Text(tr("ภาษาที่พูด"))
            } footer: {
                Text(tr("ใช้กับไมค์และโหมดคุยด้วยเสียง แยกจากภาษาของแอป"))
            }

            Section {
                Toggle(isOn: $settings.liveVoice) {
                    SettingLabel(title: "Gemini Live", detail: tr("คุยด้วยเสียงธรรมชาติแบบเรียลไทม์ พูดแทรกได้ ใช้ Gemini API key"), icon: "waveform")
                }
                if settings.liveVoice {
                    Picker(tr("เสียงของ AI"), selection: $settings.liveVoiceName) {
                        ForEach(GeminiLiveSession.voices) { voice in
                            Text("\(voice.id) · \(voice.detail)").tag(voice.id)
                        }
                    }
                }
                Toggle(isOn: $voiceBargeIn) {
                    SettingLabel(title: tr("พูดแทรกได้"), detail: tr("โหมดเสียงแบบเดิม: พูดขึ้นมาตอน AI กำลังพูด แล้ว AI จะหยุดฟังทันที"), icon: "hand.raised")
                }
            } header: {
                Text(tr("โหมดเสียง"))
            } footer: {
                if settings.geminiKey.isEmpty {
                    Text(tr("ต้องใส่ Gemini API key ก่อน ไม่อย่างนั้นจะใช้โหมดเสียงแบบเดิม"))
                }
            }

            Section {
                Picker(tr("ธีม"), selection: $settings.appearance) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } header: {
                Text(tr("โหมดสี"))
            }

            Section {
                Toggle(tr("การสั่นตอบสนอง"), isOn: $settings.haptics)
            } footer: {
                Text(tr("ธีมของแต่ละแชต (เช่น Love) เปลี่ยนได้ที่ แตะชื่อแชต → ธีมแชต"))
            }
        }
    }
}

struct PersonalSettings: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        SettingsPage(title: tr("Clay ของคุณ")) {
            Section {
                TextEditor(text: $settings.aboutUser)
                    .frame(minHeight: 120)
                    .font(.callout)
            } header: {
                Text(tr("ข้อมูลเกี่ยวกับคุณ"))
            } footer: {
                Text(tr("เช่น อาชีพ ความสนใจ หรือวิธีที่อยากให้ตอบ AI จะนำไปใช้ทุกแชต"))
            }

            Section {
                Picker(tr("สไตล์การตอบ"), selection: $settings.style) {
                    ForEach(ResponseStyle.allCases) { style in
                        Label(style.label, systemImage: style.icon).tag(style)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text(tr("สไตล์การตอบ"))
            }
        }
    }
}

struct CapabilitiesSettings: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        SettingsPage(title: tr("ความสามารถ")) {
            Section {
                Toggle(isOn: $settings.webSearch) {
                    SettingLabel(title: tr("ค้นหาเว็บ"), detail: tr("ให้ AI ค้นข้อมูลล่าสุดจากอินเทอร์เน็ต"), icon: "globe")
                }
                Toggle(isOn: $settings.artifactsEnabled) {
                    SettingLabel(title: "Artifacts", detail: tr("สร้างหน้าเว็บ แอป แผนภาพ และเอกสารแยกเป็นการ์ด"), icon: "square.stack.3d.up")
                }
                Toggle(isOn: $settings.inlineVisualsEnabled) {
                    SettingLabel(title: tr("กราฟและแผนภาพในคำตอบ"), detail: tr("ให้ AI วาดกราฟ แผนภาพ และภาพประกอบแทรกในคำตอบทันที"), icon: "chart.xyaxis.line")
                }
                Toggle(isOn: $settings.fileCreationEnabled) {
                    SettingLabel(title: tr("สร้างไฟล์"), detail: tr("ให้ AI สร้างไฟล์ให้ดาวน์โหลด เช่น CSV (เปิดใน Excel), Markdown, โค้ด"), icon: "doc.badge.plus")
                }
                Toggle(isOn: $settings.showThinking) {
                    SettingLabel(title: tr("แสดงความคิด"), detail: tr("ดูขั้นตอนการคิดของ AI ก่อนตอบ"), icon: "sparkles")
                }
                Toggle(isOn: $settings.memoryEnabled) {
                    SettingLabel(title: tr("ความจำ"), detail: tr("ให้ AI จำเรื่องสำคัญจากแชตก่อนๆ"), icon: "brain.head.profile")
                }
            }

            Section {
                NavigationLink {
                    GoogleAccountView()
                } label: {
                    SettingLabel(title: "Google",
                                 detail: GoogleAccount.snapshot.signedIn ? GoogleAccount.snapshot.email : tr("ล็อกอินเพื่อใช้ Gmail และ Google Drive"),
                                 icon: "person.badge.key")
                }
                NavigationLink {
                    ConnectorsView()
                } label: {
                    SettingLabel(title: "Connectors",
                                 detail: ConnectorManager.snapshot.isEmpty ? tr("เชื่อมต่อ Notion, GitHub, Home Assistant และอื่นๆ")
                                     : ConnectorManager.snapshot.map(\.name).joined(separator: ", "),
                                 icon: "puzzlepiece.extension")
                }
                NavigationLink {
                    ImageGenSettingsView()
                } label: {
                    SettingLabel(title: tr("สร้างรูปภาพ"),
                                 detail: ImageGenerator.isEnabled ? ImageGenerator.provider.label : tr("ปิดอยู่"),
                                 icon: "photo.on.rectangle.angled")
                }
                NavigationLink {
                    AgentSettingsView()
                } label: {
                    SettingLabel(title: "Agent",
                                 detail: settings.agentEnabled ? tr("เปิดอยู่ · ปฏิทิน แผนที่ แอป ข้อความ คำสั่งลัด") : tr("ปิดอยู่"),
                                 icon: "wand.and.stars")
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
        SettingsPage(title: tr("ความเป็นส่วนตัว")) {
            Section {
                Toggle(isOn: Binding(
                    get: { settings.appLockEnabled },
                    set: { newValue in
                        let reason = newValue ? tr("ยืนยันเพื่อเปิดการล็อกแอป") : tr("ยืนยันเพื่อปิดการล็อกแอป")
                        Biometrics.authenticate(reason: reason) { ok in
                            if ok { settings.appLockEnabled = newValue }
                        }
                    }
                )) {
                    SettingLabel(title: trf("ล็อกด้วย %@", Biometrics.label),
                                 detail: tr("ต้องยืนยันตัวตนทุกครั้งที่เปิดแอป"),
                                 icon: Biometrics.icon)
                }
                .disabled(!Biometrics.available)
            }

            Section {
                HStack {
                    Text(tr("แชตทั้งหมด"))
                    Spacer()
                    Text("\(store.conversations.count)").foregroundStyle(Theme.textSecondary)
                }
                HStack {
                    Text(tr("โปรเจกต์"))
                    Spacer()
                    Text("\(store.projects.count)").foregroundStyle(Theme.textSecondary)
                }
                HStack {
                    Text(tr("ความจำ"))
                    Spacer()
                    Text("\(store.memories.count)").foregroundStyle(Theme.textSecondary)
                }
            } header: {
                Text(tr("ข้อมูลในเครื่องนี้"))
            } footer: {
                Text(tr("แชต ไฟล์ และความจำทั้งหมดเก็บอยู่ในเครื่องนี้เท่านั้น ข้อความจะถูกส่งไปยังผู้ให้บริการ AI ที่คุณเลือกเฉพาะตอนที่ถามเท่านั้น"))
            }
        }
    }
}

struct AppInfoSettings: View {
    @EnvironmentObject private var settings: AppSettings
    var closeSettings: () -> Void

    var body: some View {
        SettingsPage(title: tr("แอป")) {
            Section {
                HStack(spacing: 14) {
                    MaliLogo(size: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Clay").font(.headline)
                        Text(tr("โดย Claycover'Teams"))
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                        Text(trf("เวอร์ชัน %@", Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"))
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(.vertical, 6)
            }

            Section {
                Button {
                    closeSettings()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        UserDefaults.standard.set("", forKey: "whatsNewSeen")
                    }
                } label: {
                    Label(tr("มีอะไรใหม่ใน Clay 10"), systemImage: "sparkles")
                }
            }

            Section {
                Button(tr("แสดงหน้าต้อนรับอีกครั้ง")) {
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
                    Text(models.isEmpty ? tr("ดึงรายชื่อโมเดลจาก Groq") : tr("รีเฟรชรายชื่อ"))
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
            Text(tr("โมเดลทั้งหมดบน Groq"))
        } footer: {
            Text(error ?? (settings.groqKey.isEmpty ? tr("ใส่ Groq key ก่อนนะครับ") : tr("แตะชื่อโมเดลเพื่อใช้ (ไม่ใช่โหมด Auto)")))
        }
    }

    private func load() {
        loading = true
        error = nil
        let key = settings.groqKey.trimmingCharacters(in: .whitespacesAndNewlines)
        Task { @MainActor in
            do {
                models = try await AIService.listGroqModels(key: key)
                if models.isEmpty { error = tr("ไม่พบโมเดล") }
            } catch {
                self.error = error.localizedDescription
            }
            loading = false
        }
    }
}

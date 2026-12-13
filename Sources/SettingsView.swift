import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var store: ChatStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDeleteAll = false

    var body: some View {
        NavigationStack {
            Form {
                if !ModelOption.claudeLocked {
                Section {
                    SecureField("sk-ant-…", text: $settings.anthropicKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Link("รับ key ที่ console.anthropic.com", destination: URL(string: "https://console.anthropic.com/settings/keys")!)
                        .font(.footnote)
                } header: {
                    Text("Claude API key")
                } footer: {
                    Text("ต้องเติมเครดิตในบัญชี API ก่อนใช้งาน (คนละส่วนกับแพ็กเกจ Claude Pro)")
                }

                }

                Section {
                    SecureField("AIza…", text: $settings.geminiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Link("รับ key ฟรีที่ aistudio.google.com", destination: URL(string: "https://aistudio.google.com/apikey")!)
                        .font(.footnote)
                } header: {
                    Text("Gemini API key")
                } footer: {
                    Text("key ถูกเก็บใน Keychain ของเครื่องนี้เท่านั้น")
                }

                Section {
                    Picker("ผู้ให้บริการ", selection: $settings.customProvider) {
                        ForEach(Provider.allCases.filter { !ModelOption.isProviderLocked($0) }) { p in
                            Text(p.displayName).tag(p)
                        }
                    }
                    TextField("model id เช่น gemini-4-hydrogen", text: $settings.customModelID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("ใช้โมเดลนี้") {
                        settings.modelID = "custom"
                    }
                    .disabled(settings.customModelID.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("โมเดลกำหนดเอง")
                } footer: {
                    Text("ใช้เมื่อมีโมเดลรุ่นใหม่ที่ยังไม่อยู่ในรายการ ตอนนี้ใช้: \(settings.currentModel.id)")
                }

                Section {
                    TextEditor(text: $settings.systemPrompt)
                        .frame(minHeight: 110)
                        .font(.callout)
                    Toggle("แสดงความคิด (Thinking)", isOn: $settings.showThinking)
                    Stepper(value: $settings.maxTokens, in: 1000...64000, step: 1000) {
                        HStack {
                            Text("ความยาวคำตอบสูงสุด")
                            Spacer()
                            Text("\(settings.maxTokens) tokens")
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                } header: {
                    Text("คำสั่งระบบและการตอบ")
                } footer: {
                    Text("คำสั่งระบบ (System prompt) ใช้กำหนดบุคลิกและสไตล์การตอบของ AI")
                }

                Section {
                    NavigationLink {
                        MemoryListView()
                            .environmentObject(store)
                            .environmentObject(settings)
                    } label: {
                        HStack {
                            Label("ความจำ (Memory)", systemImage: "brain.head.profile")
                            Spacer()
                            Text(settings.memoryEnabled ? "\(store.memories.count) รายการ" : "ปิดอยู่")
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                } footer: {
                    Text("AI จำเรื่องสำคัญจากแชตก่อนๆ ได้เอง ดู แก้ หรือลบได้ทุกเมื่อ")
                }

                Section {
                    TextEditor(text: $settings.aboutUser)
                        .frame(minHeight: 90)
                        .font(.callout)
                    Picker("สไตล์การตอบ", selection: $settings.style) {
                        ForEach(ResponseStyle.allCases) { style in
                            Text(style.label).tag(style)
                        }
                    }
                    Toggle("ค้นหาเว็บอัตโนมัติ", isOn: $settings.webSearch)
                    Toggle("Artifacts (หน้าเว็บ แอป แผนภาพ เอกสาร)", isOn: $settings.artifactsEnabled)
                } header: {
                    Text("ข้อมูลเกี่ยวกับคุณและสไตล์")
                } footer: {
                    Text("เช่น อาชีพ ความสนใจ หรือวิธีที่อยากให้ตอบ AI จะนำไปใช้ทุกแชต การค้นหาเว็บของ Claude มีค่าใช้จ่ายเพิ่มต่อครั้ง")
                }

                Section("ส่วนตัว") {
                    TextField("ชื่อของคุณ (ใช้ทักทาย)", text: $settings.userName)
                    Picker("ธีม", selection: $settings.appearance) {
                        ForEach(AppearanceMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    Toggle("การสั่นตอบสนอง", isOn: $settings.haptics)
                    Toggle("ล็อกแอปด้วย \(Biometrics.label)", isOn: Binding(
                        get: { settings.appLockEnabled },
                        set: { newValue in
                            if newValue {
                                Biometrics.authenticate(reason: "ยืนยันเพื่อเปิดการล็อกแอป") { ok in
                                    if ok { settings.appLockEnabled = true }
                                }
                            } else {
                                Biometrics.authenticate(reason: "ยืนยันเพื่อปิดการล็อกแอป") { ok in
                                    if ok { settings.appLockEnabled = false }
                                }
                            }
                        }
                    ))
                    .disabled(!Biometrics.available)
                    Button("แสดงหน้าต้อนรับอีกครั้ง") {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                            settings.hasOnboarded = false
                        }
                    }
                }

                Section {
                    Button("ลบแชตทั้งหมด", role: .destructive) {
                        confirmDeleteAll = true
                    }
                } footer: {
                    Text("มีแชตทั้งหมด \(store.conversations.count) ห้อง เก็บไว้ในเครื่องนี้เท่านั้น")
                }

                Section {
                    HStack {
                        Text("เวอร์ชัน")
                        Spacer()
                        Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("ตั้งค่า")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("เสร็จ") { dismiss() }
                }
            }
            .confirmationDialog("ลบแชตทั้งหมด?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                Button("ลบทั้งหมด", role: .destructive) { store.deleteAll() }
                Button("ยกเลิก", role: .cancel) {}
            } message: {
                Text("ลบแล้วกู้คืนไม่ได้")
            }
        }
    }
}
